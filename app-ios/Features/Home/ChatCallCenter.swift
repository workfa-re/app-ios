import Combine
import SwiftUI
import Supabase
#if os(iOS)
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
    @Published var meetingURL: URL?
    private var customRing: UUID?
    private var inAppAudio = false
    @Published private(set) var speaker = false
    private var lastPeer = Date.distantPast
    private let client = JobBridgeSupabaseClient.shared
    private let device: UUID
    private var ticket = 0
    private var mediaTask: Task<Void,Never>?
    private var mediaID: UUID?
    private var lastKeep = Date.distantPast
    private var lastSuccess = Date.distantPast
    private var interfaceIsWatching = false
    #if os(iOS)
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
                let _: UUID = try await client.rpc("chat_rtc_start",params:["p_application_id": conversation.id.uuidString,
                    "p_device":device.uuidString,"p_call":id.uuidString,"p_kind":kind]).execute().value
            }
            await refresh()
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
            try await update(call, "accept")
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
        reset()
        do { try await update(previous,"end") } catch { errorText="Die Verbindung wurde hier beendet." }
    }
    func reset() {
        ticket += 1; mediaTask?.cancel(); mediaTask=nil; mediaID=nil
        #if os(iOS)
        if let call, call.kind != nil { JobBridgeCallKit.shared.ended(call.id) }
        rtc?.stop(); rtc=nil
        JobBridgeCallKit.shared.ring(nil)
        audio?.stop(); audio=nil
        if inAppAudio { JobBridgeCallKit.shared.deactivateInAppAudio(); inAppAudio = false }
        #endif
        customRing = nil; minimized = false; systemRinging = false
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
        #endif
    }
    func toggleSpeaker() {
        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .none : .speaker)
            speaker.toggle()
        } catch { errorText = "Die Audioausgabe konnte nicht umgeschaltet werden." }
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
        #if os(iOS)
        if call?.incoming == false { JobBridgeCallKit.shared.connected(id) }
        #endif
    }
    func mediaFailed(_ id: UUID) async {
        guard call?.id == id else { return }
        await endFromSystem(); errorText = "Die Medienverbindung wurde unterbrochen."
    }
    private func refresh() async {
        ticket += 1; let version=ticket
        do {
            if let call, call.status == "active", Date.now.timeIntervalSince(lastKeep)>10 {
                lastKeep = .now; try await update(call,"keep")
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
                    reset()
                    if previous.status == "active", let link = try? await meeting(for: previous.id, action: "find"), call == nil {
                        meetingURL = link
                    }
                }
                return
            }
            if call?.id != next.id { reset(); lastKeep = .now; meetingURL = nil }
            #if os(iOS)
            if next.incoming, next.status == "ringing", next.kind != nil {
                if foreground, UIApplication.shared.applicationState == .active, !JobBridgeCallKit.shared.isReported(next.id) {
                    let ringVersion = ticket
                    let allowed: Bool? = try? await client.rpc("chat_rtc_foreground_ring", params: ["p_call": next.id, "p_device": device]).execute().value
                    guard !Task.isCancelled, ringVersion == ticket, call == nil || call?.id == next.id else { return }
                    if allowed == true && foreground && !JobBridgeCallKit.shared.isReported(next.id) {
                        customRing = next.id; systemRinging = false
                    } else { customRing = nil; systemRinging = true }
                } else { customRing = nil; systemRinging = true }
            } else {
                systemRinging = false
                JobBridgeCallKit.shared.ring(nil)
            }
            #endif
            if call != next {
                call=next
                #if os(iOS)
                if next.kind != nil {
                    if next.status == "ringing", next.incoming {
                        if customRing == next.id {
                            if let file = Bundle.main.url(forResource: "ChatRing", withExtension: "wav") {
                                JobBridgeCallKit.shared.ring(file)
                            }
                        } else {
                        JobBridgeCallKit.shared.reportNewIncomingCall(id:next.id,name:next.partner_name,video:next.kind == "video") { [weak self] error in
                            if error != nil { Task { @MainActor in if self?.call?.id == next.id { await self?.endFromSystem() } } }
                        }
                        }
                    } else if next.status == "ringing" { JobBridgeCallKit.shared.outgoing(next) }
                    JobBridgeCallKit.shared.syncPending()
                } else if next.incoming && next.status == "ringing", let file=Bundle.main.url(forResource:"ChatRing",withExtension:"wav") {
                    JobBridgeCallKit.shared.ring(file)
                } else { JobBridgeCallKit.shared.ring(nil) }
                #endif
            }
            #if os(iOS)
            if next.kind != nil && next.status == "active" {
                if rtc == nil {
                    let engine = JobBridgeRTCMedia(self,next)
                    rtc = engine; mediaID = next.id; mediaTask = Task { await engine.start() }
                }
                rtc?.receive(next.remote_sdp)
            }
            #endif
            if next.kind == nil, next.status == "active", mediaID != next.id {
                mediaID=next.id
                mediaTask=Task { await stream(next.id) }
            }
        } catch {
            if version == ticket, call != nil, Date.now.timeIntervalSince(lastSuccess)>16 {
                reset(); errorText="Die Verbindung wurde unterbrochen."
            }
        }
    }
    #if os(iOS)
    func useSystemRinger(for id: UUID) {
        guard call?.id == id || call == nil else { return }
        customRing = nil; systemRinging = true; JobBridgeCallKit.shared.ring(nil)
    }
    func enterBackground() {
        guard let call, customRing == call.id, call.status == "ringing" else { return }
        useSystemRinger(for: call.id)
        JobBridgeCallKit.shared.reportNewIncomingCall(id: call.id, name: call.partner_name, video: call.kind == "video") { _ in }
    }
    #endif

    func enterMeeting() async {
        guard !busy, let current = call, current.status == "active" else { return }
        busy = true
        defer { busy = false }
        do {
            let link = try await meeting(for: current.id, action: "create")
            guard call?.id == current.id else { return }
            await endFromSystem()
            meetingURL = link
        } catch { errorText = "Der Meetingraum konnte nicht geöffnet werden. Dein Anruf läuft weiter." }
    }

    private func meeting(for id: UUID, action: String) async throws -> URL {
        let session = try await client.auth.session
        var request = URLRequest(url: URL(string: "https://app.workfa.re/api/chat/meetings")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["action": action, "callId": id.uuidString])
        let (body, response) = try await URLSession.shared.data(for: request)
        struct MeetingResponse: Decodable { let meetingId: UUID }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              client.auth.currentSession?.user.id == session.user.id else { throw URLError(.userAuthenticationRequired) }
        let meeting = try JSONDecoder().decode(MeetingResponse.self, from: body)
        return URL(string: "https://app.workfa.re/app-home/meeting/" + meeting.meetingId.uuidString.lowercased())!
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

struct ChatCallPresentation: View {
    @ObservedObject var center: ChatCallCenter
    var body: some View {
        if let call=center.call { ChatCallOverlay(center:center,call:call) }
    }
}

struct ChatCallOverlay: View {
    @ObservedObject var center: ChatCallCenter
    let call: ChatCall
    @State private var connectedAt: Date?

    var body: some View {
        VStack(spacing: 20) {
            if call.status == "active" {
                HStack {
                    Button { center.minimized = true } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Anruf verkleinern")
                    Spacer()
                    if let connectedAt { Text(connectedAt, style: .timer).monospacedDigit().foregroundStyle(.secondary).fixedSize() }
                }
            }
            Spacer(minLength: 0)
            #if os(iOS)
            if let media = center.rtc {
                CallVisualStage(media: media, name: call.partner_name)
            } else { identity }
            #else
            identity
            #endif
            VStack(spacing: 6) {
                Text(verbatim: call.partner_name).font(.largeTitle.bold()).multilineTextAlignment(.center)
                Text(call.status == "active" ? (center.connected ? "Verbunden" : "Verbindung wird aufgebaut …") :
                     call.incoming ? "Eingehender Anruf" : "Es klingelt …")
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Spacer(minLength: 4)
            if call.status == "active" {
                ViewThatFits(in: .horizontal) {
                    HStack { audioControls }
                    VStack { audioControls }
                }
                #if os(iOS)
                if let media = center.rtc { CallVisualControls(media: media) }
                #endif
                if call.kind != nil {
                    Button { Task { await center.enterMeeting() } } label: {
                        Label("Ins Meeting wechseln", systemImage: "person.2").font(.subheadline.weight(.semibold))
                    }.buttonStyle(.glass).disabled(center.busy)
                }
            }
            HStack(spacing: 14) {
                if call.incoming, call.status == "ringing" {
                    Button { Task { await center.accept() } } label: {
                        Label("Annehmen", systemImage: "phone.fill").frame(minHeight: 38)
                    }.tint(.green).disabled(center.busy)
                }
                Button { Task { await center.end() } } label: {
                    Label(call.status == "ringing" && call.incoming ? "Ablehnen" : "Auflegen", systemImage: "phone.down.fill")
                        .frame(minHeight: 38)
                }.tint(.red)
            }.buttonStyle(.glassProminent).padding(.bottom, 8)
        }.padding(22).frame(maxWidth: 600, maxHeight: .infinity)
        .frame(maxWidth: .infinity).background(JobBridgeTheme.canvas.ignoresSafeArea()).interactiveDismissDisabled()
        .onChange(of: center.connected, initial: true) { _, available in
            if available && connectedAt == nil { connectedAt = .now }
        }
    }

    private var identity: some View { CallMonogram(name: call.partner_name) }

    @ViewBuilder private var audioControls: some View {
        Button { center.toggleMute() } label: {
            Label(center.muted ? "Ton ein" : "Stumm", systemImage: center.muted ? "mic.slash.fill" : "mic.fill")
        }
        .buttonStyle(.glass).accessibilityValue(center.muted ? "Ein" : "Aus")
        Button { center.toggleSpeaker() } label: {
            Label("Lautsprecher", systemImage: center.speaker ? "speaker.wave.3.fill" : "speaker.wave.2")
        }.buttonStyle(.glass).accessibilityValue(center.speaker ? "Ein" : "Aus")
    }
}

private struct CallMonogram: View {
    let name: String
    var body: some View {
        Text(verbatim: name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined().uppercased())
            .font(.system(.largeTitle, design: .rounded).weight(.semibold)).foregroundStyle(JobBridgeTheme.buttonBlue)
            .frame(width: 92, height: 92).background(JobBridgeTheme.buttonBlue.opacity(0.10), in: .circle).accessibilityHidden(true)
    }
}

#if os(iOS)
private struct CallVisualStage: View {
    @ObservedObject var media: JobBridgeRTCMedia
    let name: String
    var body: some View {
        if media.visual != .off || media.remoteVisual != .off {
            JobBridgeRTCMediaView(media: media).frame(maxHeight: 280).clipShape(.rect(cornerRadius: 18))
                .accessibilityLabel(media.remoteVisual == .screen ? "Geteilter Bildschirm" : "Videobild")
        } else { CallMonogram(name: name) }
    }
}

private struct CallVisualControls: View {
    @ObservedObject var media: JobBridgeRTCMedia
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button { Task { await media.setVisual(media.visual == .camera ? .off : .camera) } } label: {
                    Label(media.visual == .camera ? "Kamera aus" : "Kamera ein", systemImage: media.visual == .camera ? "video.fill" : "video")
                }
                Button { Task { await media.setVisual(media.visual == .screen ? .off : .screen) } } label: {
                    Label(media.visual == .screen ? "Teilen beenden" : "JobBridge teilen", systemImage: "rectangle.on.rectangle")
                }.accessibilityHint("Teilt den Bildschirm dieser App mit deinem Gesprächspartner.")
            }.buttonStyle(.glass).disabled(media.switchingVisual).font(.subheadline)
            if let message = media.visualError { Text(verbatim: message).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}
#endif
