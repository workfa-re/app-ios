#if os(iOS)
import SwiftUI
import LiveKit

struct ChatCallPresentation: View {
    @ObservedObject var center: ChatCallCenter
    var body: some View {
        if let call = center.call {
            ChatCallOverlay(center: center, call: call).id(call.id)
        }
    }
}

private struct ChatCallOverlay: View {
    @ObservedObject var center: ChatCallCenter
    let call: ChatCall
    @State private var contacts = false
    @State private var confirmEnd = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.13, green: 0.18, blue: 0.23), Color(red: 0.055, green: 0.07, blue: 0.09)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            if let media = center.roomMedia {
                RoomStage(media: media, room: media.room, name: call.partner_name, avatar: center.partnerAvatar)
            } else if let media = center.rtc {
                PeerStage(media: media, name: call.partner_name, avatar: center.partnerAvatar)
            } else if call.status == "ringing" {
                VStack(spacing: 12) {
                    CallIdentity(name: call.partner_name, avatar: center.partnerAvatar).padding(.bottom, 8)
                    Text(verbatim: call.partner_name).font(.largeTitle.weight(.semibold))
                        .multilineTextAlignment(.center).lineLimit(3).padding(.horizontal)
                    Text(call.incoming ? "Eingehender Anruf" : "Es klingelt …")
                        .font(.body).foregroundStyle(.secondary)
                }
            } else { CallIdentity(name: call.partner_name, avatar: center.partnerAvatar) }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if call.status == "active" { header.padding(.horizontal, 16).padding(.bottom, 8) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 12) {
                if let message = center.mediaMessage {
                    Text(verbatim: message).font(.footnote).multilineTextAlignment(.center)
                    if !center.connected { Button("Erneut versuchen") { center.retryMedia() }.buttonStyle(.glass) }
                }
                if call.status == "active" {
                    if let engine = center.roomMedia { roomControls(engine) }
                    else if let engine = center.rtc { peerControls(engine) }
                    else { controls(camera: nil, onCam: {}, flip: nil, more: { EmptyView() }) }
                } else {
                    HStack(spacing: 28) {
                        CallAction(title: call.incoming ? "Ablehnen" : "Auflegen", symbol: "phone.down.fill", color: .red) {
                            Task { await center.end() }
                        }
                        if call.incoming {
                            CallAction(title: "Annehmen", symbol: "phone.fill", color: .green) { Task { await center.accept() } }
                                .disabled(center.busy)
                        }
                    }
                }
            }.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 18)
        }
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .sheet(isPresented: $contacts) {
            if let media = center.roomMedia { CallContacts(media: media) }
        }
        .confirmationDialog("Meeting für alle beenden?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Für alle beenden", role: .destructive) { Task { await center.closeMeeting() } }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if call.status == "active" {
                Button { center.minimized = true } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large).accessibilityLabel("Anruf verkleinern")
            }
            VStack(alignment: .leading, spacing: 2) {
                if let media = center.roomMedia {
                    RoomHeading(room: media.room, name: call.partner_name)
                } else { Text(verbatim: call.partner_name).font(.headline).lineLimit(1) }
                if let start = center.connectedAt {
                    Text(start, style: .timer).monospacedDigit().fixedSize().accessibilityLabel("Anrufdauer")
                } else if let media = center.roomMedia {
                    RoomConnectionLabel(room: media.room)
                } else { Text("Verbindung wird aufgebaut …") }
            }.font(.subheadline).foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 0)
        }
    }

    private func roomControls(_ engine: ChatRoomMedia) -> some View {
        RoomMediaControls(media: engine) { camera, ready, flip in
            controls(camera: camera, cameraReady: ready, onCam: { Task { await engine.toggleCamera() } }, flip: flip) {
                if engine.info.canInvite ?? engine.info.canManage {
                    Button("Person hinzufügen", systemImage: "person.badge.plus") { contacts = true }
                }
                ShareLink(item: engine.info.url) { Label("Anruflink teilen", systemImage: "square.and.arrow.up") }
                Button(engine.screen ? "Freigabe beenden" : "JobBridge-Bildschirm teilen", systemImage: "rectangle.on.rectangle") {
                    Task { await engine.toggleScreen() }
                }
                if engine.info.canManage {
                    Button("Für alle beenden", systemImage: "phone.down", role: .destructive) { confirmEnd = true }
                }
            }
        }
    }

    private func peerControls(_ engine: JobBridgeRTCMedia) -> some View {
        PeerMediaControls(media: engine) { camera, flip in
            controls(camera: camera, onCam: { Task { await engine.setVisual(camera ? .off : .camera) } }, flip: flip) {
                Button(engine.requestedVisual == .screen ? "Freigabe beenden" : "JobBridge-Bildschirm teilen", systemImage: "rectangle.on.rectangle") {
                    Task { await engine.setVisual(engine.requestedVisual == .screen ? .off : .screen) }
                }
            }
        }
    }

    private func controls<Content: View>(camera: Bool?, cameraReady: Bool = true, onCam: @escaping () -> Void,
                                         flip: (() -> Void)?, @ViewBuilder more: () -> Content) -> some View {
        HStack(spacing: 8) {
            CallAction(title: "Mikrofon", symbol: center.muted ? "mic.slash.fill" : "mic.fill",
                       active: center.muted) { center.toggleMute() }
                .accessibilityValue(center.muted ? "Stumm" : "Ein")
            if let camera {
                CallAction(title: "Kamera", symbol: camera ? "video.fill" : "video.slash.fill", active: camera, action: onCam)
                    .disabled(!cameraReady)
                    .accessibilityValue(camera ? "Ein" : "Aus")
            }
            if camera == nil {
                CallAction(title: "Audio", symbol: center.speaker ? "speaker.wave.3.fill" : "speaker.wave.2", active: center.speaker) {
                    center.toggleSpeaker()
                }.accessibilityLabel("Lautsprecher").accessibilityValue(center.speaker ? "Ein" : "Aus")
            } else {
                Menu {
                    Toggle(isOn: Binding(get: { center.speaker }, set: { _ in center.toggleSpeaker() })) {
                        Label("Lautsprecher", systemImage: "speaker.wave.2")
                    }
                    if let flip { Button("Kamera drehen", systemImage: "camera.rotate") { flip() } }
                    more()
                } label: { CallGlyph(title: "Mehr", symbol: "ellipsis") }.buttonStyle(.plain)
            }
            CallAction(title: "Auflegen", symbol: "phone.down.fill", color: .red) { Task { await center.end() } }
        }.frame(maxWidth: 350)
    }
}

private struct RoomHeading: View {
    @ObservedObject var room: Room
    let name: String
    var body: some View {
        let count = room.remoteParticipants.count + 1
        if count > 2 { Text("Gruppenanruf · \(count)").font(.headline).lineLimit(1) }
        else { Text(verbatim: name).font(.headline).lineLimit(1) }
    }
}

private struct RoomConnectionLabel: View {
    @ObservedObject var room: Room
    var body: some View {
        Text(room.connectionState == .connected ? "Warten auf weitere Teilnehmer …" : "Verbindung wird aufgebaut …")
    }
}

private struct CallGlyph: View {
    let title: String
    let symbol: String
    var active = false
    var color: Color?
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                .foregroundStyle(active && color == nil ? .black : .white)
                .frame(width: 52, height: 52)
                .background { if let color { Circle().fill(color) } else if active { Circle().fill(.white) } }
                .glassEffect(.regular.interactive(), in: .circle)
            Text(verbatim: title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
        }.frame(maxWidth: 84).contentShape(.rect).accessibilityElement(children: .combine)
    }
}

private struct CallAction: View {
    let title: String
    let symbol: String
    var active = false
    var color: Color?
    let action: () -> Void
    var body: some View {
        Button(action: action) { CallGlyph(title: title, symbol: symbol, active: active, color: color) }.buttonStyle(.plain)
    }
}

private struct CallIdentity: View {
    let name: String
    var avatar: URL? = nil
    var body: some View {
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        Text(verbatim: initials).font(.system(size: 54, weight: .medium, design: .rounded)).foregroundStyle(.white)
            .frame(width: 128, height: 128).background(.white.opacity(0.11), in: .circle)
            .overlay {
                if let avatar {
                    AsyncImage(url: avatar) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                    }.clipShape(.circle)
                }
            }.accessibilityHidden(true)
    }
}

private struct RoomMediaControls<Content: View>: View {
    @ObservedObject var media: ChatRoomMedia
    let content: (Bool, Bool, (() -> Void)?) -> Content
    var body: some View {
        VStack(spacing: 8) {
            if media.reconnecting { Text("Verbindung wird wiederhergestellt …").font(.footnote) }
            if let error = media.error { Text(verbatim: error).font(.footnote) }
            content(media.camera, media.readyToPublish && !media.switching, media.camera ? { Task { await media.flip() } } : nil)
        }
    }
}
private struct PeerMediaControls<Content: View>: View {
    @ObservedObject var media: JobBridgeRTCMedia
    let content: (Bool, (() -> Void)?) -> Content
    var body: some View {
        VStack(spacing: 8) {
            if let error = media.visualError { Text(verbatim: error).font(.footnote) }
            if media.requestedVisual != media.visual && !media.switchingVisual {
                Text("Videoverbindung wird vorbereitet …").font(.footnote)
            }
            content(media.requestedVisual == .camera, media.visual == .camera ? { Task { await media.flip() } } : nil)
        }
    }
}

private struct PeerStage: View {
    @ObservedObject var media: JobBridgeRTCMedia
    let name: String
    let avatar: URL?
    var body: some View {
        CallStage(hasSelf: media.visual == .camera, hasRemote: media.remoteVisual != .off, name: name, avatar: avatar,
                  flip: { Task { await media.flip() } }) {
            RTCTrackView(track: media.localVideo, mirrored: media.front)
        } remote: {
            RTCTrackView(track: media.remoteVideo, mirrored: false)
        }
    }
}

private struct RoomStage: View {
    @ObservedObject var media: ChatRoomMedia
    @ObservedObject var room: Room
    let name: String
    let avatar: URL?

    var body: some View {
        let peers = room.remoteParticipants.values.sorted { ($0.identity?.stringValue ?? "") < ($1.identity?.stringValue ?? "") }
        let hasRemote = peers.count > 1 || peers.contains { $0.isCameraEnabled() || $0.isScreenShareEnabled() }
        CallStage(hasSelf: media.camera, hasRemote: hasRemote, name: name, avatar: avatar, flip: { Task { await media.flip() } }) {
            RoomTile(participant: room.localParticipant, local: true, fallback: "Du")
        } remote: {
            if peers.count == 1, let first = peers.first {
                RoomTile(participant: first, local: false, fallback: name)
            } else if !peers.isEmpty {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 7)], spacing: 7) {
                        ForEach(peers, id: \.identity) { participant in
                            RoomTile(participant: participant, local: false, fallback: "Teilnehmer")
                                .aspectRatio(0.82, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                        }
                    }.padding(8)
                }
            }
        }
    }
}

private struct RoomTile: View {
    @ObservedObject var participant: Participant
    let local: Bool
    let fallback: String

    var body: some View {
        let sharing = !local && participant.isScreenShareEnabled()
        let publication = participant.videoTracks.first { $0.source == (sharing ? .screenShareVideo : .camera) }
        if publication?.isMuted == false, let track = publication?.track as? VideoTrack {
            SwiftUIVideoView(track, layoutMode: sharing ? .fit : .fill, mirrorMode: local ? .auto : .off)
                .accessibilityLabel(sharing ? "Geteilter Bildschirm" : local ? "Eigenes Kamerabild" : "Kamera von " + (participant.name ?? fallback))
        } else {
            ZStack {
                Color.black.opacity(0.16)
                CallIdentity(name: participant.name ?? fallback)
            }.accessibilityLabel(participant.name ?? fallback)
        }
    }
}

private struct CallStage<Local: View, Remote: View>: View {
    let hasSelf: Bool
    let hasRemote: Bool
    let name: String
    let avatar: URL?
    let flip: () -> Void
    @ViewBuilder var local: () -> Local
    @ViewBuilder var remote: () -> Remote
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomTrailing) {
                if hasRemote && !(expanded && hasSelf) {
                    remote().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if hasSelf {
                    local().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { CallIdentity(name: name, avatar: avatar).frame(maxWidth: .infinity, maxHeight: .infinity) }
                if hasSelf {
                    VStack(alignment: .trailing, spacing: 8) {
                        if hasRemote {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(duration: 0.28)) { expanded.toggle() }
                            } label: {
                                Group { if expanded { remote() } else { local() } }
                                    .frame(width: min(112, geo.size.width * 0.29), height: min(150, geo.size.height * 0.36))
                                    .clipped().background(.black).clipShape(.rect(cornerRadius: 16))
                                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.3)) }
                            }.buttonStyle(.plain).accessibilityLabel(expanded ? "Gespräch wieder groß anzeigen" : "Eigenes Bild vergrößern")
                        }
                        Button("Kamera drehen", systemImage: "camera.rotate.fill", action: flip)
                            .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                    }.padding(12)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.clipped()
    }
}

private struct CallContacts: View {
    @ObservedObject var media: ChatRoomMedia
    @State private var contacts: [ChatSavedContact] = []
    @State private var loading = true
    @State private var inviting: UUID?
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView("Kontakte laden") }
                else if contacts.isEmpty {
                    ContentUnavailableView("Keine gespeicherten Kontakte", systemImage: "person.2")
                } else {
                    ForEach(contacts) { contact in
                        let member = media.info.members.contains { $0.id == contact.id }
                        Button {
                            inviting = contact.id
                            Task {
                                defer { inviting = nil }
                                do { try await media.invite(contact.id) }
                                catch { notice = "Die Einladung konnte nicht gesendet werden." }
                            }
                        } label: {
                            HStack {
                                ChatRecipientRow(conversation: contact.identity, showsPreview: false)
                                if member { Image(systemName: "checkmark").accessibilityLabel("Bereits eingeladen") }
                                else if inviting == contact.id { ProgressView() }
                            }
                        }.disabled(member || inviting != nil)
                    }
                }
            }
            .navigationTitle("Person hinzufügen").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } } }
            .alert("Einladung", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK") {}
            } message: { Text(notice ?? "") }
            .task {
                defer { loading = false }
                do { contacts = try await ChatActivityService.contacts() }
                catch { if !Task.isCancelled { notice = "Die Kontakte konnten nicht geladen werden." } }
            }
        }.presentationDetents([.medium, .large])
    }
}
#endif
