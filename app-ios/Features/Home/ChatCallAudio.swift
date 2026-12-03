#if os(iOS)
import AVFAudio
import Foundation

/// A bounded live stream. The database handles invitations; audio only travels on the private socket.
@MainActor final class ChatCallAudio {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let rate: Double = 16_000
    private var installed = false
    private var output: AVAudioFormat?
    private var queuedSamples = 0
    private var generation = UUID()
    private var continuation: AsyncStream<Data>.Continuation?
    private let muted = OSAllocatedUnfairLock(initialState: false)

    @MainActor func start() throws -> AsyncStream<Data> {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord,mode:.voiceChat,options:[.allowBluetoothHFP])
        try session.setActive(true)
        let input = engine.inputNode
        try input.setVoiceProcessingEnabled(true)
        let source = input.outputFormat(forBus:0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let wire = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:rate,channels:1,interleaved:false),
              let playback = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1),
              let converter = AVAudioConverter(from:source,to:wire) else { throw CocoaError(.featureUnsupported) }
        output = playback
        engine.attach(player)
        engine.connect(player,to:engine.mainMixerNode,format:playback)
        let (stream, sink) = AsyncStream<Data>.makeStream(bufferingPolicy:.bufferingNewest(2))
        continuation = sink
        let gate = muted
        input.installTap(onBus:0,bufferSize:AVAudioFrameCount(max(1,source.sampleRate * 0.08)),format:source,
                         block: Self.capture(converter, source: source, wire: wire, gate: gate, sink: sink))
        installed=true
        engine.prepare(); try engine.start(); player.play()
        return stream
    }
    private nonisolated static func capture(_ converter: AVAudioConverter, source: AVAudioFormat, wire: AVAudioFormat,
                                             gate: OSAllocatedUnfairLock<Bool>,sink: AsyncStream<Data>.Continuation) -> AVAudioNodeTapBlock {
        { buffer,_ in
            guard !gate.withLock({ $0 }) else { return }
            let frames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * wire.sampleRate / source.sampleRate)) + 8
            guard let packet = AVAudioPCMBuffer(pcmFormat:wire,frameCapacity:frames) else { return }
            var consumed = false
            var error: NSError?
            converter.convert(to:packet,error:&error) { _,status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true; status.pointee = .haveData; return buffer
            }
            guard error == nil, packet.frameLength > 0, let samples = packet.int16ChannelData?[0] else { return }
            sink.yield(Data(bytes:samples,count:Int(packet.frameLength) * 2))
        }
    }
    func setMuted(_ value: Bool) { muted.withLock { $0=value } }

    @MainActor func receive(_ data: Data) {
        guard data.count >= 2, data.count <= 16_384, data.count.isMultiple(of:2), queuedSamples < 5_600,
              let output, engine.isRunning else { return }
        let count = data.count/2
        guard let buffer=AVAudioPCMBuffer(pcmFormat:output,frameCapacity:AVAudioFrameCount(count)),
              let dest=buffer.floatChannelData?[0] else { return }
        data.withUnsafeBytes { bytes in
            for i in 0..<count { dest[i] = Float(Int16(littleEndian:bytes.loadUnaligned(fromByteOffset:i*2,as:Int16.self))) / 32768 }
        }
        buffer.frameLength=AVAudioFrameCount(count)
        queuedSamples += count
        let token = generation
        player.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.queuedSamples = max(0,self.queuedSamples-count)
            }
        }
    }
    @MainActor func stop() {
        continuation?.finish(); continuation=nil
        if installed { engine.inputNode.removeTap(onBus:0); installed=false }
        player.stop(); engine.stop()
        generation=UUID(); queuedSamples=0
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
}
import os
#endif
