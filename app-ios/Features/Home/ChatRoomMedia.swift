#if os(iOS)
import AVFoundation
import Combine
import LiveKit

@MainActor final class ChatRoomMedia: NSObject, ObservableObject, RoomDelegate {
    let room: Room
    @Published private(set) var info: CallMeeting
    @Published private(set) var readyToPublish = false
    @Published private(set) var switching = false
    @Published private(set) var error: String?
    @Published private(set) var camera = false
    @Published private(set) var screen = false
    @Published private(set) var reconnecting = false
    private weak var center: ChatCallCenter?
    private let callID: UUID
    private var stopped = false
    private var initialized = false

    init(info: CallMeeting, center: ChatCallCenter, call: UUID) {
        self.info = info
        self.center = center
        callID = call
        let options = RoomOptions(defaultCameraCaptureOptions: CameraCaptureOptions(position: .front),
                                  defaultScreenShareCaptureOptions: ScreenShareCaptureOptions(useBroadcastExtension: false, useScreenCaptureKit: false))
        room = Room(roomOptions: options)
        super.init()
        room.add(delegate: self)
    }

    func connect(device: UUID, microphone: Bool, video: Bool) async throws {
        let credentials: CallRoomCredentials = try await ChatMeetingService.request("join", meeting: info.meetingId, device: device)
        guard !stopped else { throw CancellationError() }
        try await room.connect(url: credentials.serverUrl, token: credentials.token)
        guard !stopped else { await room.disconnect(); throw CancellationError() }
        if microphone {
            try await room.localParticipant.setMicrophone(enabled: true)
            if center?.muted == true { try await room.localParticipant.setMicrophone(enabled: false) }
        }
        initialized = !stopped
        readyToPublish = initialized && room.connectionState == .connected
        if video && readyToPublish { await toggleCamera() }
        participantsChanged()
    }

    func setMuted(_ muted: Bool) async {
        guard !stopped else { return }
        do {
            if !muted, !(await AVAudioApplication.requestRecordPermission()) {
                throw URLError(.noPermissionsToReadFile)
            }
            guard !stopped else { return }
            try await room.localParticipant.setMicrophone(enabled: !muted)
        } catch {
            if !stopped { center?.roomMuteFailed(callID, actualMuted: !room.localParticipant.isMicrophoneEnabled()) }
        }
    }

    func toggleCamera() async {
        guard !stopped, readyToPublish, room.connectionState == .connected, !switching else { return }
        switching = true
        defer { switching = false }
        let enabling = !camera
        if enabling, !(await AVCaptureDevice.requestAccess(for: .video)) {
            error = "Erlaube den Kamerazugriff in den iOS-Einstellungen."
            return
        }
        guard !stopped else { return }
        do {
            try await room.localParticipant.setCamera(enabled: enabling)
            camera = room.localParticipant.isCameraEnabled()
            error = nil
        } catch { self.error = "Die Kamera konnte nicht umgeschaltet werden." }
    }

    func flip() async {
        guard !stopped, !switching, camera,
              let track = room.localParticipant.videoTracks.first(where: { $0.source == .camera })?.track as? LocalVideoTrack,
              let capturer = track.capturer as? CameraCapturer else { return }
        switching = true
        defer { switching = false }
        do { _ = try await capturer.switchCameraPosition() }
        catch { self.error = "Die andere Kamera ist gerade nicht verfügbar." }
    }

    func toggleScreen() async {
        guard !stopped, !switching else { return }
        switching = true
        defer { switching = false }
        do {
            try await room.localParticipant.setScreenShare(enabled: !screen)
            screen = room.localParticipant.isScreenShareEnabled()
            error = nil
        } catch { self.error = "Die Bildschirmfreigabe wurde nicht umgeschaltet." }
    }

    func invite(_ id: UUID) async throws {
        let newInfo: CallMeeting = try await ChatMeetingService.request("invite", meeting: info.meetingId, contact: id)
        guard !stopped else { throw CancellationError() }
        info = newInfo
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        room.remove(delegate: self)
        Task { await room.disconnect() }
    }

    private func participantsChanged() {
        guard !stopped else { return }
        let count = room.remoteParticipants.count
        if count > 0 { center?.mediaConnected(callID) }
        center?.roomParticipantsChanged(callID, count: count)
    }

    nonisolated func room(_ room: Room, participantDidConnect participant: RemoteParticipant) {
        Task { @MainActor in participantsChanged() }
    }
    nonisolated func room(_ room: Room, participantDidDisconnect participant: RemoteParticipant) {
        Task { @MainActor in participantsChanged() }
    }
    nonisolated func room(_ room: Room, didUpdateConnectionState state: ConnectionState, from old: ConnectionState) {
        Task { @MainActor in
            guard !stopped else { return }
            reconnecting = state == .reconnecting
            readyToPublish = initialized && state == .connected
            if state == .connected { participantsChanged() }
        }
    }
    nonisolated func room(_ room: Room, didDisconnectWithError error: LiveKitError?) {
        Task { @MainActor in
            guard !stopped else { return }
            if error == nil { await center?.endFromSystem() }
            else { await center?.mediaFailed(callID) }
        }
    }
    nonisolated func room(_ room: Room, participant: LocalParticipant, didUnpublishTrack publication: LocalTrackPublication) {
        Task { @MainActor in
            guard !stopped else { return }
            screen = room.localParticipant.isScreenShareEnabled()
            camera = room.localParticipant.isCameraEnabled()
        }
    }
}
#endif
