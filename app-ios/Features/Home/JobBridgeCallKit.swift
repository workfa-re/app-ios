#if os(iOS)
import AVFAudio
import CallKit
import LiveKit
import UIKit
@preconcurrency import WebRTC

@MainActor final class JobBridgeCallKit: NSObject, CXProviderDelegate {
    static let shared = JobBridgeCallKit()
    private let provider: CXProvider
    private let controller = CXCallController()
    private var reported = Set<UUID>()
    private var reporting: [UUID: [(Error?) -> Void]] = [:]
    private var pending: [CXAction] = []
    private var monitors: [UUID: Task<Void,Never>] = [:]
    weak var center: ChatCallCenter?

    private override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportedHandleTypes = [.generic]
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: .main)
        RTCAudioSession.sharedInstance().useManualAudio = true
        audio.prepareRoomEngine()
    }

    func isReported(_ id: UUID) -> Bool { reported.contains(id) }

    private let audio = CallAudioLifecycle()
    private var ringURL: URL?

    func ring(_ url: URL?) {
        guard url != ringURL else { return }
        ringURL = url
        audio.ring(url)
    }

    func activateInAppAudio(failed: @escaping @MainActor @Sendable () -> Void) {
        audio.activate(failed: failed)
    }

    func deactivateInAppAudio() { audio.deactivate() }
    func speaker(_ enabled: Bool, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        audio.speaker(enabled, completion: completion)
    }

    private func info(_ name: String, video: Bool) -> CXCallUpdate {
        let value = CXCallUpdate()
        value.remoteHandle = CXHandle(type: .generic, value: name)
        value.localizedCallerName = name
        value.hasVideo = video
        value.supportsGrouping = false
        value.supportsUngrouping = false
        value.supportsHolding = false
        value.supportsDTMF = false
        return value
    }

    func reportNewIncomingCall(id: UUID, name: String, video: Bool, completion: @escaping (Error?) -> Void) {
        if reporting[id] != nil {
            reporting[id]?.append(completion)
            return
        }
        guard reported.insert(id).inserted else { completion(nil); return }
        reporting[id] = [completion]
        center = ChatCallCenter.shared
        provider.reportNewIncomingCall(with: id, update: info(name, video: video)) { error in
            Task { @MainActor in
                let callbacks = self.reporting.removeValue(forKey: id) ?? []
                let duplicate = (error as? CXErrorCodeIncomingCallError)?.code == .callUUIDAlreadyExists
                let failure = duplicate ? nil : error
                if failure != nil { self.reported.remove(id) }
                else if self.reported.contains(id) {
                    self.monitors[id] = Task { await ChatCallCenter.shared.monitorIncoming(id) }
                    self.syncPending()
                } else {
                    // The peer hung up while the system was still processing the report.
                    self.provider.reportCall(with: id, endedAt: .now, reason: .remoteEnded)
                }
                for callback in callbacks { callback(failure) }
            }
        }
    }

    func outgoing(_ call: ChatCall) {
        guard reported.insert(call.id).inserted else { return }
        let action = CXStartCallAction(call: call.id, handle: CXHandle(type: .generic, value: call.partner_name))
        let video = call.kind == "video"
        action.isVideo = video
        controller.request(CXTransaction(action: action)) { error in
            Task { @MainActor in
                if error != nil {
                    self.reported.remove(call.id)
                    if self.center?.call?.id == call.id {
                        await self.center?.endFromSystem()
                        self.center?.errorText = "Der Anruf konnte auf diesem iPhone nicht gestartet werden."
                    }
                }
                else { self.provider.reportCall(with: call.id, updated: self.info(call.partner_name, video: video)) }
            }
        }
    }

    func connected(_ id: UUID) { provider.reportOutgoingCall(with: id, connectedAt: .now) }
    func ended(_ id: UUID) {
        monitors.removeValue(forKey:id)?.cancel()
        let abandoned = pending.filter { ($0 as? CXCallAction)?.callUUID == id }
        pending.removeAll { ($0 as? CXCallAction)?.callUUID == id }
        for action in abandoned { action.fail() }
        guard reported.remove(id) != nil else { return }
        provider.reportCall(with: id, endedAt: .now, reason: .remoteEnded)
    }
    func answer(_ id: UUID) async throws { try await controller.request(CXTransaction(action: CXAnswerCallAction(call: id))) }
    func mute(_ id: UUID, _ value: Bool) async throws {
        try await controller.request(CXTransaction(action: CXSetMutedCallAction(call: id, muted: value)))
    }
    func hangUp(_ id: UUID) async throws { try await controller.request(CXTransaction(action: CXEndCallAction(call: id))) }

    func syncPending() {
        guard let call = center?.call else { return }
        let ready = pending.filter { ($0 as? CXCallAction)?.callUUID == call.id }
        pending.removeAll { ($0 as? CXCallAction)?.callUUID == call.id }
        for action in ready { deliver(action) }
    }
    private func deliver(_ action: CXAction) {
        guard let item = action as? CXCallAction else { action.fail(); return }
        guard let center, center.call?.id == item.callUUID else {
            if !pending.contains(where: { $0.uuid == action.uuid }) { pending.append(action) }
            Task { await self.center?.wake() }
            return
        }
        Task {
            if action is CXAnswerCallAction {
                if await center.answerFromSystem() { action.fulfill() } else { action.fail() }
            } else if action is CXEndCallAction {
                monitors.removeValue(forKey:item.callUUID)?.cancel()
                reported.remove(item.callUUID)
                await center.endFromSystem()
                action.fulfill()
            } else { action.fail() }
        }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        configureAudio()
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: .now)
        action.fulfill()
    }
    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) { configureAudio(); deliver(action) }
    private func configureAudio() { audio.configure() }
    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) { audio.systemActive(true) }
    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) { audio.systemActive(false) }
    func provider(_ provider: CXProvider, perform action: CXEndCallAction) { deliver(action) }
    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        guard let center, center.call?.id == action.callUUID else { action.fail(); return }
        center.setMute(action.isMuted); action.fulfill()
    }
    func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) { pending.removeAll { $0.uuid == action.uuid } }
    func providerDidReset(_ provider: CXProvider) {
        monitors.values.forEach { $0.cancel() }; monitors.removeAll()
        reported.removeAll(); pending.removeAll()
        guard let call = center?.call else { return }
        Task {
            if call.incoming && call.status == "ringing" { await center?.systemRingerDidReset(for: call.id) }
            else if center?.call?.id == call.id { await center?.endFromSystem() }
        }
    }
}

// Audio hardware reconfiguration can block for seconds after a route change.
// Serialize ring, session activation and teardown independently of UI and signaling.
private nonisolated final class CallAudioLifecycle: @unchecked Sendable {
    private let queue = DispatchQueue(label: "me.rezan.jobbridge.call-audio", qos: .userInitiated)
    private var player: AVAudioPlayer?

    func ring(_ url: URL?) {
        queue.async {
            self.player?.stop()
            self.player = nil
            guard let url else { return }
            self.player = try? AVAudioPlayer(contentsOf: url)
            self.player?.numberOfLoops = -1
            self.player?.play()
        }
    }

    func prepareRoomEngine() {
        queue.async {
            AudioManager.shared.audioSession.isAutomaticConfigurationEnabled = false
            try? AudioManager.shared.setEngineAvailability(.none)
        }
    }

    func speaker(_ enabled: Bool, completion: @escaping @MainActor @Sendable (Bool) -> Void) {
        queue.async {
            do {
                try AVAudioSession.sharedInstance().overrideOutputAudioPort(enabled ? .speaker : .none)
                Task { @MainActor in completion(true) }
            } catch { Task { @MainActor in completion(false) } }
        }
    }
    func configure() {
        queue.async { try? self.configureSession() }
    }

    private func configureSession() throws {
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
    }

    func activate(failed: @escaping @MainActor @Sendable () -> Void) {
        queue.async {
            do {
                try self.configureSession()
                let session = AVAudioSession.sharedInstance()
                try session.setActive(true)
                self.setWebRTCAudio(true)
            } catch { Task { @MainActor in failed() } }
        }
    }

    func deactivate() {
        queue.async {
            self.setWebRTCAudio(false)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func systemActive(_ active: Bool) { queue.async { self.setWebRTCAudio(active) } }

    private func setWebRTCAudio(_ active: Bool) {
        let session = AVAudioSession.sharedInstance()
        let media = RTCAudioSession.sharedInstance()
        try? AudioManager.shared.setEngineAvailability(active ? .default : .none)
        if active {
            media.audioSessionDidActivate(session)
            media.isAudioEnabled = true
        } else {
            media.isAudioEnabled = false
            media.audioSessionDidDeactivate(session)
        }
    }
}
#endif
