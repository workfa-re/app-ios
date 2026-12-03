import Combine
import SwiftUI
import Supabase
#if os(iOS)
import LiveKit
import AVFAudio
import AVFoundation
#endif

nonisolated struct ChatCall: Identifiable, Decodable, Equatable {
    let id, application_id: UUID
    let incoming: Bool
    let status, partner_name: String
    let kind, remote_sdp: String?
}

@MainActor final class ChatCallCenter: ObservableObject {
    static let shared = ChatCallCenter()
    @Published private(set) var call: ChatCall?
    @Published var errorText: String?
    @Published private(set) var muted = false
    @Published private(set) var connected = false
    @Published private(set) var busy = false
    var foreground = true
    @Published var minimized = false
    @Published private(set) var systemRinging = false
    @Published private(set) var partnerAvatar: URL?
    @Published private(set) var connectedAt: Date?
    @Published private(set) var mediaMessage: String?
    private var detached = false
    private var supplemental = false
    private var closingRoomTask: Task<Void, Never>?
    private var customRing: UUID?
    private var systemRing: UUID?
    private var inAppAudio = false
    @Published private(set) var speaker = false
    private var lastPeer = Date.distantPast
    private let client = JobBridgeSupabaseClient.shared
    private let device: UUID
    private var ticket = 0
    private var refreshTask: Task<Void, Never>?
    private var mediaTask: Task<Void,Never>?
    private var mediaID: UUID?
    private var lastKeep = Date.distantPast
    private var lastSuccess = Date.distantPast
    private var interfaceIsWatching = false
    #if os(iOS)
    @Published private(set) var roomMedia: ChatRoomMedia?
    @Published private(set) var rtc: JobBridgeRTCMedia?
    private var audio: ChatCallAudio?
    #endif

    init() {
        #if os(iOS)
        device = JobBridgeVoIP.installationID
        #else
        let key = "jobbridge.voice.installation"
        device = UserDefaults.standard.string(forKey:key).flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(device.uuidString,forKey:key)
        #endif
    }
    func presence(_ available: Bool) async {
        #if os(iOS)
        _ = try? await client.rpc("chat_rtc_presence",params:["p_device":AnyJSON.string(device.uuidString),"p_platform":.string("ios"),"p_available":.bool(available)]).execute()
        _ = try? await client.rpc("chat_rtc_foreground", params: ["p_device": AnyJSON.string(device.uuidString), "p_ready": .bool(available)]).execute()
        _ = try? await client.rpc("chat_app_presence",params:["p_device":AnyJSON.string(device.uuidString),"p_available":.bool(available)]).execute()
        #endif
    }
    func watch(_ user: UUID) async {
        #if os(iOS)
        JobBridgeCallKit.shared.center = self
        interfaceIsWatching = true
        defer { interfaceIsWatching = false }
        let channel = client.channel("jobbridge-ring:"+user.uuidString.lowercased()) { $0.isPrivate=true }
        let changes = channel.broadcastStream(event:"call")
        let events=Task {
            do {
                try await channel.subscribeWithError()
                for await _ in changes { guard !Task.isCancelled else { break }; await refresh() }
            } catch {}
        }
        var lastPresence = Date.distantPast
        while !Task.isCancelled {
            if Date.now.timeIntervalSince(lastPresence) >= 20 { await presence(foreground); lastPresence = .now }
            await refresh()
            do { try await Task.sleep(for:.seconds(call == nil ? 6 : 2)) } catch { break }
        }
        events.cancel()
        await client.removeChannel(channel)
        #endif
    }
    func availability(_ conversation: UUID) async -> String {
        let state: String? = try? await client.rpc("chat_rtc_availability",params:[
            "p_application_id":AnyJSON.string(conversation.uuidString),"p_app_only":.bool(true)]).execute().value
        if state == "available" { return "available" }
        let legacy: String? = try? await client.rpc("chat_call_availability",params:["p_application_id":conversation]).execute().value
        if legacy == "available" { return "legacy" }
        if state == "offline" || legacy == "offline" { return "offline" }
        return state ?? legacy ?? "loading"
    }

    func start(_ conversation: MemberConversation, kind: String = "audio", legacy: Bool = false) async {
        guard !busy, call == nil else { return }; busy=true; defer { busy=false }
        guard await permissions(video: kind == "video") else { return }
        do {
            let id = UUID()
            if legacy {
                let _: UUID = try await client.rpc("chat_start_call",params:["p_application_id": conversation.id,"p_device":device,"p_call":id]).execute().value
            } else {
                await presence(true)
                let _: UUID = try await client.rpc("chat_rtc_start_shared",params:["p_application_id": conversation.id.uuidString,
                    "p_device":device.uuidString,"p_call":id.uuidString,"p_kind":kind]).execute().value
            }
            await refresh()
            if call?.application_id == conversation.id { partnerAvatar = conversation.avatarURL }
        } catch { errorText = (error as? PostgrestError)?.message ?? "Kontakt gerade nicht erreichbar." }
    }

    func wake() async { await refresh() }
    func monitorIncoming(_ id: UUID) async {
        let deadline = Date.now.addingTimeInterval(42)
        var seen = false
        while !Task.isCancelled {
            if !interfaceIsWatching || call?.id != id { await refresh() }
            if call?.id == id { seen = true }
            else if seen || Date.now > deadline { break }
            do { try await Task.sleep(for:.seconds(2)) } catch { break }
        }
        #if os(iOS)
        if !Task.isCancelled { JobBridgeCallKit.shared.ended(id) }
        #endif
    }
    func accept() async {
        guard let call else { return }
        #if os(iOS)
        if call.kind != nil, JobBridgeCallKit.shared.isReported(call.id) {
            do { try await JobBridgeCallKit.shared.answer(call.id); return } catch {}
        }
        #endif
        _ = await answerFromSystem()
    }
    func answerFromSystem() async -> Bool {
        guard let call, call.incoming, call.status == "ringing", !busy else { return false }
        busy=true; defer { busy=false }
        guard await permissions(video: call.kind == "video") else { await endFromSystem(); return false }
        do {
            if call.kind == nil { try await update(call, "accept") }
            else { try await client.rpc("chat_rtc_accept_shared", params: ["p_call": call.id, "p_device": device]).execute() }
            #if os(iOS)
            if self.call?.id == call.id {
                JobBridgeCallKit.shared.ring(nil)
                if call.kind != nil, !JobBridgeCallKit.shared.isReported(call.id) {
                    let id = call.id
                    inAppAudio = true
                    JobBridgeCallKit.shared.activateInAppAudio { [weak self] in
                        guard let self, self.call?.id == id else { return }
                        Task { await self.mediaFailed(id) }
                    }
                }
            }
            #endif
            await refresh()
            return true
        }
        catch { errorText="Der Anruf ist nicht mehr verfügbar."; await refresh(); return false }
    }
    func end() async {
        guard let previous=call else { return }
        #if os(iOS)
        if previous.kind != nil, JobBridgeCallKit.shared.isReported(previous.id) {
            do { try await JobBridgeCallKit.shared.hangUp(previous.id); return } catch {}
        }
        #endif
        await endFromSystem()
    }
    func endFromSystem() async {
        guard let previous=call else { return }
        let localOnly = detached
        reset()
        guard !localOnly else { return }
        do { try await update(previous,"end") } catch { errorText="Die Verbindung wurde hier beendet." }
    }
    func reset() {
        ticket += 1; mediaTask?.cancel(); mediaTask=nil; mediaID=nil
        closingRoomTask?.cancel(); closingRoomTask = nil
        mediaMessage = nil; connectedAt = nil; partnerAvatar = nil; detached = false; supplemental = false
        #if os(iOS)
        if let call, call.kind != nil { JobBridgeCallKit.shared.ended(call.id) }
        roomMedia?.stop(); roomMedia = nil
        rtc?.stop(); rtc=nil
        JobBridgeCallKit.shared.ring(nil)
        audio?.stop(); audio=nil
        if inAppAudio { JobBridgeCallKit.shared.deactivateInAppAudio(); inAppAudio = false }
        #endif
        customRing = nil; systemRing = nil; minimized = false; systemRinging = false
        call=nil; connected=false; muted=false; speaker=false
    }
    func toggleMute() {
        #if os(iOS)
        if let call, call.kind != nil, JobBridgeCallKit.shared.isReported(call.id) {
            let value = !muted
            Task {
                do { try await JobBridgeCallKit.shared.mute(call.id,value) }
                catch { if self.call?.id == call.id { setMute(value) } }
            }
            return
        }
        #endif
        setMute(!muted)
    }
    func setMute(_ value: Bool) {
        muted=value
        #if os(iOS)
        audio?.setMuted(muted); rtc?.mute(muted)
        if let roomMedia { Task { await roomMedia.setMuted(value) } }
        #endif
    }
    func toggleSpeaker() {
        #if os(iOS)
        let enabled = !speaker
        let id = call?.id
        JobBridgeCallKit.shared.speaker(enabled) { [weak self] success in
            guard let self, self.call?.id == id else { return }
            if success { self.speaker = enabled }
            else { self.mediaMessage = "Die Audioausgabe konnte nicht umgeschaltet werden." }
        }
        #endif
    }
    private func permissions(video: Bool) async -> Bool {
        #if os(iOS)
        guard await AVAudioApplication.requestRecordPermission() else {
            errorText = "Erlaube JobBridge in den Einstellungen den Mikrofonzugriff."; return false
        }
        if video && AVCaptureDevice.authorizationStatus(for: .video) != .authorized {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                errorText = "Erlaube JobBridge in den Einstellungen den Kamerazugriff."; return false
            }
        }
        return true
        #else
        errorText = "Anrufe sind in der iPhone-App verfügbar."
        return false
        #endif
    }
    private func update(_ call: ChatCall,_ action: String) async throws {
        try await client.rpc(call.kind == nil ? "chat_call_update" : "chat_rtc_update",
            params:["p_call":call.id.uuidString,"p_device":device.uuidString,"p_action":action]).execute()
    }
    func signal(_ id: UUID, _ action: String, _ sdp: String) async {
        guard call?.id == id else { return }
        do {
            try await client.rpc("chat_rtc_update", params:["p_call":id.uuidString,"p_device":device.uuidString,"p_action":action,"p_sdp":sdp]).execute()
        } catch { await mediaFailed(id) }
    }
    #if os(iOS)
    func ice(for id: UUID) async throws -> [JobBridgeICEServer] {
        try await client.rpc("chat_rtc_ice",params:["p_call":id,"p_device":device]).execute().value
    }
    #endif
    func mediaConnected(_ id: UUID) {
        guard call?.id == id, !connected else { return }
        connected = true
        connectedAt = .now
        #if os(iOS)
        if call?.incoming == false { JobBridgeCallKit.shared.connected(id) }
        #endif
    }
    func mediaFailed(_ id: UUID) async {
        guard call?.id == id else { return }
        await endFromSystem(); errorText = "Die Medienverbindung wurde unterbrochen."
    }
    private func refresh() async {
        // A change can arrive after an in-flight request took its snapshot.
        // All waiters share one follow-up read without delaying the first result.
        if let running = refreshTask { await running.value }
        guard !Task.isCancelled else { return }
        if let followUp = refreshTask { await followUp.value; return }
        let task = Task {
            await fetchCurrentCall()
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    private func fetchCurrentCall() async {
        guard !detached else { return }
        let version = ticket
        do {
            if let call, call.status == "active", Date.now.timeIntervalSince(lastKeep)>10 {
                lastKeep = .now; try? await update(call,"keep")
            }
            var values: [ChatCall] = []
            do {
                values = try await client.rpc("chat_rtc_current",params:["p_device":device]).execute().value
            } catch {
                if call?.kind != nil { throw error }
            }
            if values.isEmpty, call?.kind == nil {
                values = try await client.rpc("chat_current_call",params:["p_device":device]).execute().value
            }
            guard version == ticket, !Task.isCancelled else { return }
            lastSuccess = .now
            guard let next=values.first else {
                if let previous = call {
                    #if os(iOS)
                    if let engine = roomMedia, previous.status == "active" {
                        detached = true
                        // Let the SFU deliver participant departure before deciding whether a group remains.
                        scheduleRoomDeparture(previous.id, engine: engine)
                        return
                    }
                    #endif
                    reset()
                }
                return
            }
            if call?.id != next.id {
                if call != nil { reset() }
                lastKeep = .now
            }
            #if os(iOS)
            if next.incoming, next.status == "ringing", next.kind != nil {
                let ringVersion = ticket
                await reconcileIncomingRing(next)
                guard ringVersion == ticket else { return }
            } else {
                systemRing = nil
                customRing = nil
                if systemRinging { systemRinging = false }
                if next.kind != nil || !next.incoming || next.status != "ringing" {
                    JobBridgeCallKit.shared.ring(nil)
                }
            }
            #endif
            if call != next {
                let fresh = call?.id != next.id
                call=next
                if fresh && next.incoming {
                    Task { await loadPartnerAvatar(next) }
                }
                #if os(iOS)
                if next.kind != nil {
                    if next.status == "ringing", !next.incoming { JobBridgeCallKit.shared.outgoing(next) }
                } else if next.incoming && next.status == "ringing", let file=Bundle.main.url(forResource:"ChatRing",withExtension:"wav") {
                    JobBridgeCallKit.shared.ring(file)
                } else { JobBridgeCallKit.shared.ring(nil) }
                #endif
            }
            #if os(iOS)
            if next.kind != nil { JobBridgeCallKit.shared.syncPending() }
            if next.kind != nil && next.status == "active" {
                if mediaID != next.id { beginMedia(next) }
                rtc?.receive(next.remote_sdp)
            }
            #endif
            if next.kind == nil, next.status == "active", mediaID != next.id {
                mediaID=next.id
                mediaTask=Task { await stream(next.id) }
            }
        } catch {
            if version == ticket, !detached, !connected, call != nil, Date.now.timeIntervalSince(lastSuccess)>16 {
                reset(); errorText="Die Verbindung wurde unterbrochen."
            }
        }
    }
    #if os(iOS)
    private var canRingInApp: Bool { foreground && UIApplication.shared.applicationState == .active }

    private func reconcileIncomingRing(_ incoming: ChatCall) async {
        let kit = JobBridgeCallKit.shared
        if systemRing == incoming.id { return }
        if canRingInApp, !kit.isReported(incoming.id) {
            let version = ticket
            let allowed: Bool? = try? await client.rpc("chat_rtc_foreground_ring", params: [
                "p_call": incoming.id, "p_device": device
            ]).execute().value
            guard version == ticket, systemRing != incoming.id else { return }
            if canRingInApp, !kit.isReported(incoming.id),
               allowed == true || (allowed == nil && customRing == incoming.id) {
                customRing = incoming.id
                if systemRinging { systemRinging = false }
                kit.ring(Bundle.main.url(forResource: "ChatRing", withExtension: "wav"))
                return
            }
        }
        presentSystemRing(incoming)
    }

    func useSystemRinger(for id: UUID) {
        if let call {
            guard call.id == id, call.incoming, call.status == "ringing" else { return }
        }
        customRing = nil; systemRing = id
        if !systemRinging { systemRinging = true }
        JobBridgeCallKit.shared.ring(nil)
    }

    private func presentSystemRing(_ incoming: ChatCall) {
        useSystemRinger(for: incoming.id)
        // A system filter (for example Focus) applies to this device only.
        JobBridgeCallKit.shared.reportNewIncomingCall(id: incoming.id, name: incoming.partner_name,
                                                     video: incoming.kind == "video") { _ in }
    }

    func enterBackground() {
        guard let call, customRing == call.id, call.status == "ringing" else { return }
        presentSystemRing(call)
    }

    func systemRingerDidReset(for id: UUID) async {
        guard call?.id == id, systemRing == id else { return }
        systemRing = nil
        await refresh()
    }
    #endif

    private func loadPartnerAvatar(_ current: ChatCall) async {
        async let direct = try? ChatActivityService.directInbox(offset: 0, limit: 1, matching: current.application_id)
        async let application = try? JobBridgeMemberData().conversations(offset: 0, matching: current.application_id)
        let (personal, job) = await (direct, application)
        let candidates = (personal ?? []) + (job ?? [])
        guard call?.id == current.id else { return }
        partnerAvatar = candidates.first(where: { $0.id == current.application_id })?.avatarURL
    }

    #if os(iOS)
    private func beginMedia(_ call: ChatCall) {
        mediaID = call.id
        mediaMessage = nil
        mediaTask = Task {
            do {
                let route: MeetingTransport = try await ChatMeetingService.request("transport", call: call.id, device: device)
                guard self.call?.id == call.id, !Task.isCancelled else { return }
                if route.transport == "peer" {
                    let engine = JobBridgeRTCMedia(self, call)
                    rtc = engine
                    await engine.start()
                } else if let info = route.meeting {
                    try await join(info, call: call)
                } else { throw URLError(.cannotParseResponse) }
            } catch {
                if self.call?.id == call.id && !Task.isCancelled {
                    roomMedia?.stop(); roomMedia = nil
                    mediaMessage = "Die Verbindung konnte nicht aufgebaut werden."
                }
            }
        }
    }

    private func join(_ info: CallMeeting, call: ChatCall) async throws {
        let engine = ChatRoomMedia(info: info, center: self, call: call.id)
        roomMedia = engine
        try await engine.connect(device: device, microphone: !supplemental && !muted, video: !supplemental && call.kind == "video")
    }

    func retryMedia() {
        guard let call, mediaMessage != nil, !connected else { return }
        if supplemental {
            let id = roomMedia?.info.meetingId ?? call.id
            reset()
            Task { await openMeeting(id) }
        } else { beginMedia(call) }
    }

    func roomMuteFailed(_ id: UUID, actualMuted: Bool) {
        guard call?.id == id else { return }
        muted = actualMuted
        mediaMessage = "Das Mikrofon konnte nicht umgeschaltet werden."
    }

    func roomParticipantsChanged(_ id: UUID, count: Int) {
        guard detached, !supplemental, call?.id == id, let engine = roomMedia else { return }
        if count == 0 { scheduleRoomDeparture(id, engine: engine) }
    }

    private func scheduleRoomDeparture(_ id: UUID, engine: ChatRoomMedia) {
        closingRoomTask?.cancel()
        closingRoomTask = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard call?.id == id, roomMedia === engine, !engine.reconnecting else { return }
            if engine.room.remoteParticipants.isEmpty { reset() }
        }
    }
    #endif

    func openMeeting(_ id: UUID) async {
        #if os(iOS)
        if roomMedia?.info.meetingId == id { minimized = false; return }
        guard call == nil, !busy else { errorText = "Beende zuerst deinen aktuellen Anruf."; return }
        busy = true
        defer { busy = false }
        do {
            let info: CallMeeting = try await ChatMeetingService.request("resolve", meeting: id)
            guard call == nil, !Task.isCancelled else { return }
            let name = info.members.filter { $0.id != client.auth.currentSession?.user.id }.map(\.name).prefix(2).joined(separator: ", ")
            let local = ChatCall(id: id, application_id: id, incoming: false, status: "active",
                                 partner_name: name.isEmpty ? "Meeting" : name, kind: "audio", remote_sdp: nil)
            reset()
            detached = true; supplemental = true
            call = local; muted = true; mediaID = local.id
            inAppAudio = true
            JobBridgeCallKit.shared.activateInAppAudio { [weak self] in
                guard let self, self.call?.id == id else { return }
                self.mediaMessage = "Die Audioausgabe ist gerade nicht verfügbar."
            }
            try await join(info, call: local)
        } catch {
            if call?.id == id { reset() }
            errorText = "Das Meeting ist nicht verfügbar. Prüfe, ob du mit dem eingeladenen Konto angemeldet bist."
        }
        #endif
    }

    func closeMeeting() async {
        #if os(iOS)
        guard !busy, let roomMedia, roomMedia.info.canManage else { return }
        busy = true
        defer { busy = false }
        do {
            let _: CallMeeting = try await ChatMeetingService.request("close", meeting: roomMedia.info.meetingId)
            if self.roomMedia === roomMedia { await end() }
        } catch { mediaMessage = "Das Meeting konnte nicht beendet werden." }
        #endif
    }

    private func stream(_ id: UUID) async {
        #if os(iOS)
        let channel = client.channel("jobbridge-call:"+id.uuidString.lowercased()) { $0.isPrivate=true }
        let incoming=channel.broadcastDataStream(event:"voice")
        let peer=channel.broadcastStream(event:"ready")
        do {
            try await channel.subscribeWithError()
            try Task.checkCancellation()
            guard mediaID == id else { throw CancellationError() }
            let engine=ChatCallAudio(); audio=engine
            let outgoing=try engine.start()
            lastPeer = .now
            await withTaskGroup(of:Void.self) { group in
                group.addTask { @MainActor in
                    for await packet in outgoing {
                        if Task.isCancelled { break }
                        if channel.status == .subscribed { await channel.broadcast(event:"voice",data:packet) }
                    }
                }
                group.addTask { @MainActor in
                    for await packet in incoming {
                        if Task.isCancelled { break }
                        self.connected=true; self.lastPeer = .now; engine.receive(packet)
                    }
                }
                group.addTask { @MainActor in
                    for await _ in peer {
                        if Task.isCancelled { break }
                        self.lastPeer = .now; self.connected=true
                    }
                }
                group.addTask { @MainActor in
                    while !Task.isCancelled {
                        if Date.now.timeIntervalSince(self.lastPeer)>14 { break }
                        if channel.status == .subscribed { await channel.broadcast(event:"ready",message:[:]) }
                        do { try await Task.sleep(for:.seconds(2)) } catch { break }
                    }
                }
                group.addTask {
                    for await _ in NotificationCenter.default.notifications(named: AVAudioSession.interruptionNotification) { break }
                }
                _ = await group.next(); group.cancelAll()
            }
            if !Task.isCancelled, mediaID==id { await end() }
        } catch {
            if !Task.isCancelled, mediaID == id {
                await end(); errorText="Die Audioverbindung konnte nicht aufgebaut werden."
            }
        }
        await client.removeChannel(channel)
        #endif
    }
}
