#if os(iOS)
import SwiftUI
import Combine
import AVFoundation
@preconcurrency import ReplayKit
@preconcurrency import WebRTC

nonisolated struct JobBridgeICEServer: Decodable {
    let urls: [String]
    let username, credential: String?
}

nonisolated enum CallVisual: String { case off, camera, screen }

@MainActor final class JobBridgeRTCMedia: NSObject, ObservableObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    private static let factory = RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                                         decoderFactory: RTCDefaultVideoDecoderFactory())
    @Published private(set) var localVideo: RTCVideoTrack?
    @Published private(set) var remoteVideo: RTCVideoTrack?
    @Published private(set) var visual: CallVisual = .off
    @Published private(set) var remoteVisual: CallVisual = .off
    @Published private(set) var switchingVisual = false
    @Published var visualError: String?
    private var videoSource: RTCVideoSource?
    private var controls: RTCDataChannel?
    private var sharingScreen = false
    private weak var center: ChatCallCenter?
    private let call: ChatCall
    private var peer: RTCPeerConnection?
    private var camera: RTCCameraVideoCapturer?
    private var audio: RTCAudioTrack?
    private var received = false, closed = false, ready = false
    private var remoteSDP: String?
    private var timeout: Task<Void,Never>?
    private var disconnectTimeout: Task<Void,Never>?
    init(_ center: ChatCallCenter,_ call: ChatCall) {
        self.center = center; self.call = call; self.remoteSDP = call.remote_sdp
        self.remoteVisual = call.kind == "video" ? .camera : .off
    }
    private let constraints = RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)

    func start() async {
        do {
            guard let center else { return }
            let servers = try await center.ice(for:call.id)
            guard !closed else { return }
            let config = RTCConfiguration()
            config.sdpSemantics = .unifiedPlan
            config.iceServers = servers.map { RTCIceServer(urlStrings:$0.urls,username:$0.username,credential:$0.credential) }
            guard let pc = Self.factory.peerConnection(with:config,constraints:constraints,delegate:self) else { throw MediaError.unavailable }
            peer = pc
            let microphone = Self.factory.audioTrack(with:Self.factory.audioSource(with:constraints),trackId:"audio")
            audio = microphone
            microphone.isEnabled = !center.muted
            pc.add(microphone,streamIds:["jobbridge"])
            let source = Self.factory.videoSource()
            let track = Self.factory.videoTrack(with: source, trackId: "video")
            track.isEnabled = false
            videoSource = source; localVideo = track
            pc.add(track, streamIds: ["jobbridge"])
            if !call.incoming, let channel = pc.dataChannel(forLabel: "jobbridge-media-v1", configuration: RTCDataChannelConfiguration()) {
                attachControls(channel)
            }
            if call.kind == "video" { try await startCamera(source); visual = .camera; track.isEnabled = true }
            guard !closed else { return }
            timeout = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(40)) } catch { return }
                if let self { await self.center?.mediaFailed(self.call.id) }
            }
            if !call.incoming { try await sendLocal(try await pc.offer(for:constraints), on:pc) }
            ready = true
            try await applyRemote()
        } catch { if !closed { await center?.mediaFailed(call.id) } }
    }
    private enum MediaError: Error { case unavailable }
    private func startCamera(_ source: RTCVideoSource) async throws {
        let capture = RTCCameraVideoCapturer(delegate:source)
        let devices = RTCCameraVideoCapturer.captureDevices()
        guard let device = devices.first(where: { $0.position == .front }) ?? devices.first else { throw MediaError.unavailable }
        let formats = RTCCameraVideoCapturer.supportedFormats(for:device).filter { $0.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 24 && $0.minFrameRate <= 24 } }
        guard let format = formats.min(by: { abs(CMVideoFormatDescriptionGetDimensions($0.formatDescription).width-640) <
            abs(CMVideoFormatDescriptionGetDimensions($1.formatDescription).width-640) }) else { throw MediaError.unavailable }
        camera = capture
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
            capture.startCapture(with:device,format:format,fps:24) { error in
                if let error { continuation.resume(throwing:error) } else { continuation.resume() }
            }
        }
        if closed { await capture.stopCapture() }
    }

    func setVisual(_ value: CallVisual) async {
        guard !closed, !switchingVisual, let source = videoSource else { return }
        guard value == .off || peer?.remoteDescription?.sdp.contains("m=video") == true else {
            visualError = "Die Gegenstelle unterstützt in diesem Anruf nur Audio."; return
        }
        switchingVisual = true
        defer { switchingVisual = false }
        visualError = nil
        localVideo?.isEnabled = false
        if let camera { await camera.stopCapture(); self.camera = nil }
        if sharingScreen { sharingScreen = false; try? await RPScreenRecorder.shared().stopCapture() }
        visual = .off; announce()
        guard !closed else { return }
        do {
            switch value {
            case .off: return
            case .camera:
                guard await AVCaptureDevice.requestAccess(for: .video), !closed else {
                    if !closed { visualError = "Erlaube den Kamerazugriff in den iOS-Einstellungen." }; return
                }
                try await startCamera(source)
            case .screen:
                let recorder = RPScreenRecorder.shared()
                guard recorder.isAvailable else { throw MediaError.unavailable }
                recorder.isMicrophoneEnabled = false
                recorder.isCameraEnabled = false
                let capture = RTCVideoCapturer(delegate: source)
                try await recorder.startCapture { [weak self] buffer, type, error in
                    if error != nil {
                        Task { @MainActor in
                            guard let self, self.sharingScreen else { return }
                            await self.setVisual(.off)
                        }
                        return
                    }
                    guard type == .video, let image = CMSampleBufferGetImageBuffer(buffer) else { return }
                    let seconds = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                    guard seconds.isFinite, seconds >= 0 else { return }
                    let raw = CMGetAttachment(buffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber
                    let rotation: RTCVideoRotation = switch raw?.intValue {
                    case 3: ._180
                    case 6: ._90
                    case 8: ._270
                    default: ._0
                    }
                    let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: image), rotation: rotation, timeStampNs: Int64(seconds * 1e9))
                    source.capturer(capture, didCapture: frame)
                }
                if closed { try? await recorder.stopCapture(); return }
                sharingScreen = true
            }
            guard !closed else { return }
            visual = value; localVideo?.isEnabled = true; announce()
        } catch { if !closed { visualError = value == .screen ? "Die Bildschirmfreigabe wurde nicht gestartet." : "Die Kamera konnte nicht gestartet werden." } }
    }

    private func attachControls(_ channel: RTCDataChannel) {
        guard !closed, channel.label == "jobbridge-media-v1" else { return }
        controls = channel; channel.delegate = self; announce()
    }
    private func announce() {
        guard controls?.readyState == .open else { return }
        _ = controls?.sendData(RTCDataBuffer(data: Data(visual.rawValue.utf8), isBinary: false))
    }
    nonisolated func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        Task { @MainActor in if !closed { announce() } }
    }
    nonisolated func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard !buffer.isBinary, buffer.data.count <= 8, let raw = String(data: buffer.data, encoding: .utf8), let value = CallVisual(rawValue: raw) else { return }
        Task { @MainActor in if !closed { remoteVisual = value } }
    }
    private func sendLocal(_ desc: RTCSessionDescription, on pc: RTCPeerConnection) async throws {
        guard !closed else { return }
        try await pc.setLocalDescription(desc)
        for _ in 0..<55 {
            if pc.iceGatheringState == .complete || closed { break }
            try await Task.sleep(for:.milliseconds(100))
        }
        guard !closed, let actual = pc.localDescription else { return }
        await center?.signal(call.id,desc.type == .offer ? "offer" : "answer",actual.sdp)
    }
    func receive(_ sdp: String?) {
        guard let sdp, remoteSDP != sdp || !received else { return }
        remoteSDP = sdp
        Task {
            do { try await applyRemote() }
            catch { if !closed { await center?.mediaFailed(call.id) } }
        }
    }
    private func applyRemote() async throws {
        guard ready, !closed, !received, let pc = peer, let remoteSDP else { return }
        received = true
        try await pc.setRemoteDescription(RTCSessionDescription(type:call.incoming ? .offer : .answer,sdp:remoteSDP))
        if call.incoming && !closed { try await sendLocal(try await pc.answer(for:constraints),on:pc) }
    }
    func mute(_ muted: Bool) { audio?.isEnabled = !muted }
    func stop() {
        closed = true; ready = false
        timeout?.cancel(); disconnectTimeout?.cancel()
        audio?.isEnabled = false; localVideo?.isEnabled = false; camera?.stopCapture()
        if sharingScreen { sharingScreen = false; RPScreenRecorder.shared().stopCapture { _ in } }
        controls?.delegate = nil; controls?.close(); controls = nil
        peer?.delegate = nil; peer?.close(); peer = nil
        localVideo = nil; remoteVideo = nil; camera = nil; audio = nil
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        Task { @MainActor in
            guard !closed else { return }
            switch newState {
            case .connected: timeout?.cancel(); disconnectTimeout?.cancel(); center?.mediaConnected(call.id)
            case .failed: await center?.mediaFailed(call.id)
            case .disconnected:
                disconnectTimeout?.cancel()
                disconnectTimeout = Task {
                    do { try await Task.sleep(for:.seconds(12)) } catch { return }
                    await self.center?.mediaFailed(self.call.id)
                }
            default: break
            }
        }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didAdd rtpReceiver: RTCRtpReceiver,streams: [RTCMediaStream]) {
        guard let track = rtpReceiver.track as? RTCVideoTrack else { return }
        Task { @MainActor in if !closed { remoteVideo = track } }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didChange newState: RTCIceConnectionState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didGenerate candidate: RTCIceCandidate) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection,didOpen dataChannel: RTCDataChannel) {
        Task { @MainActor in attachControls(dataChannel) }
    }
}

struct JobBridgeRTCMediaView: View {
    @ObservedObject var media: JobBridgeRTCMedia
    var body: some View {
        ZStack(alignment:.bottomTrailing) {
            if media.remoteVisual != .off {
                RTCTrackView(track: media.remoteVideo, mirrored: false).background(.black)
            }
            if media.visual != .off {
                RTCTrackView(track: media.localVideo, mirrored: media.visual == .camera)
                    .frame(maxWidth: media.remoteVisual == .off ? .infinity : 84, maxHeight: media.remoteVisual == .off ? .infinity : 112)
                    .clipShape(.rect(cornerRadius: 12)).padding(media.remoteVisual == .off ? 0 : 10)
            }
        }
    }
}

private struct RTCTrackView: UIViewRepresentable {
    let track: RTCVideoTrack?
    let mirrored: Bool
    final class Coordinator { var track: RTCVideoTrack? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame:.zero)
        view.videoContentMode = mirrored ? .scaleAspectFill : .scaleAspectFit
        if mirrored { view.transform = CGAffineTransform(scaleX:-1,y:1) }
        return view
    }
    func updateUIView(_ uiView: RTCMTLVideoView,context: Context) {
        guard context.coordinator.track !== track else { return }
        context.coordinator.track?.remove(uiView)
        track?.add(uiView); context.coordinator.track = track
    }
    static func dismantleUIView(_ uiView: RTCMTLVideoView,coordinator: Coordinator) { coordinator.track?.remove(uiView) }
}
#endif
