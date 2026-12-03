import SwiftUI
import Supabase
import PhotosUI

struct ConversationView: View {
    let conversation: MemberConversation
    let userID: UUID
    let onChange: () -> Void
    private let data = JobBridgeMemberData()
    private let savedDraft: ChatDraft

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var messages: [MemberMessage] = []
    @State private var initial = true
    @State private var loadFailed = false
    @State private var canLoadOlder = false
    @State private var loadingOlder = false
    @State private var wasAtBottom = true
    @State private var historyOverflows = false
    @StateObject private var typing = ChatTyping()
    @FocusState private var draftFocused: Bool
    @State private var draft = ""
    @State private var pendingText: String?
    @State private var nonce = UUID()
    @State private var sending = false
    @State private var sendError: String?
    @State private var changed = false
    @State private var refreshTicket = UUID()
    @State private var lastAcknowledged: UUID?

    @State private var writable: Bool
    @EnvironmentObject private var calls: ChatCallCenter
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: ChatPhotoAttachment?
    @State private var loadingPhoto = false
    @State private var deleting: MemberMessage?
    @StateObject private var callHistory = ChatCallHistory()
    @State private var showPhotos = false
    @State private var showActions = false
    @State private var showVideoAction = false
    @State private var planning = false
    @State private var showDetails = false
    @State private var activity: ChatActivity?
    @State private var viewportWidth: CGFloat = 390
    @State private var callInfo: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showContact = false
    @State private var deletionCutoff: Date?

    init(conversation: MemberConversation, userID: UUID, onChange: @escaping () -> Void) {
        let file = ChatDraft(owner: userID, conversation: conversation.id)
        savedDraft = file
        _draft = State(initialValue: file.read())
        self.conversation = conversation
        self.userID = userID
        self.onChange = onChange
        _writable = State(initialValue: conversation.canWrite)
        let local = UserDefaults.standard.data(forKey: ChatLocalState.key(userID)) ?? Data()
        _deletionCutoff = State(initialValue: ChatLocalState(data: local).deleted[conversation.id])
    }

    private var partner: String {
        if let name = conversation.partner?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return conversation.isDirect ? "Kontakt" : "Kontakt zum Job"
    }
    private var timeline: [ChatTimelineRow] {
        var byID = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, ChatTimelineRow.message($0)) })
        let deleted = Set(messages.filter { $0.deletedAt != nil }.map(\.id))
        for event in callHistory.events where !deleted.contains(event.id) { byID[event.id] = .call(event) }
        return byID.values.filter { row in deletionCutoff.map { (row.date ?? .distantPast) > $0 } ?? true }
            .sorted { ($0.date ?? .distantPast, $0.id.uuidString) < ($1.date ?? .distantPast, $1.id.uuidString) }
    }
    private var canSend: Bool { photo != nil || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let visible = timeline
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 5) {
                    if canLoadOlder && (deletionCutoff.map { (messages.first?.date ?? .distantPast) > $0 } ?? true) {
                        Button("Ältere Nachrichten laden") { Task { await loadOlder() } }
                            .frame(minHeight: 44).disabled(loadingOlder)
                    }
                    if callHistory.hasOlder {
                        Button("Ältere Anrufe laden") { Task { await callHistory.refresh(conversation.id, older: true) } }.frame(minHeight: 44)
                    }
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, row in
                        if let date = row.date, index == 0 || !Calendar.current.isDate(date, inSameDayAs: visible[index - 1].date ?? .distantPast) {
                            Text(verbatim: Self.dayTitle(date))
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(.thinMaterial, in: .capsule).padding(.vertical, 8)
                        }
                        switch row {
                        case .message(let message):
                            ChatBubble(message: message, direct: conversation.isDirect, own: message.senderID == userID) { deleting = message }.id(row.id)
                        case .call(let event):
                            ChatCallHistoryRow(item:event, thread:conversation.id, writable:writable) {
                                await callHistory.refresh(conversation.id)
                            } dial: { kind in Task { await beginCall(kind) } }.id(row.id)
                        }
                    }
                    if callHistory.failed {
                        Button("Anrufverlauf erneut laden") { Task { await callHistory.refresh(conversation.id) } }.frame(minHeight: 44)
                    }
                    if loadFailed {
                        Button("Nachrichten erneut laden") { Task { await refresh() } }.frame(minHeight: 44)
                    }
                }
                .frame(maxWidth: 620).padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
            }
            .overlay {
                if visible.isEmpty && initial { ProgressView() }
                if visible.isEmpty && !initial && !loadFailed {
                    ContentUnavailableView(writable ? "Noch keine Nachrichten" : "Keine Nachrichten",
                                           systemImage: "bubble.left.and.bubble.right",
                                           description: writable ? Text(conversation.isDirect ? "Schreib die erste Nachricht." : "Schreib die erste Nachricht zum Job.") : nil)
                }
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.top, for: .alignment)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentSize.height > g.visibleRect.height + 1
            } action: { _, overflows in
                historyOverflows = overflows
                if overflows && wasAtBottom, let last = visible.last?.id { reader.scrollTo(last, anchor: .bottom) }
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.visibleRect.height } action: { previous, current in
                if current < previous && wasAtBottom && historyOverflows, let last = visible.last?.id {
                    reader.scrollTo(last, anchor: .bottom)
                }
            }
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentSize.height - g.visibleRect.maxY < 70
            } action: { _, near in wasAtBottom = near }
            .onChange(of: visible.last?.id) { previous, latest in
                guard historyOverflows, let latest, previous == nil || wasAtBottom || visible.last?.own(userID) == true else { return }
                withAnimation(previous == nil || reduceMotion ? nil : .easeOut(duration: 0.18)) { reader.scrollTo(latest, anchor: .bottom) }
            }
        }
        .background(JobBridgeTheme.canvas.ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                if let sendError { Text(verbatim: sendError).font(.footnote).foregroundStyle(.red) }
                if typing.partnerIsTyping && writable { ChatTypingIndicator(name: partner) }
                if writable { composer }
                else {
                    Label("Chat geschlossen", systemImage: "lock.fill").font(.subheadline.weight(.semibold))
                    Text("Du kannst hier keine Nachrichten mehr senden.").font(.footnote).foregroundStyle(.secondary)
                    if !conversation.isDirect, activity?.job != nil {
                        Button("Früheren Auftrag ansehen") { showDetails = true }.font(.subheadline)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background { if !writable { Rectangle().fill(.bar) } }
        }
        .navigationTitle("")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(removing: .title)
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
        .toolbar {
            ToolbarItem(placement: contactPlacement) {
                HStack(spacing: 2) {
                    Button { showContact = true } label: {
                        HStack(spacing: 8) {
                            if !typeSize.isAccessibilitySize {
                                ChatAvatar(conversation: conversation, size: 32)
                            }
                            Text(verbatim: partner)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: nameWidth, alignment: .leading)
                                .accessibilityIdentifier("chat.partnerName")
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(partner)
                    .accessibilityHint("Öffnet das Profil.")
                    .accessibilityIdentifier("chat.profile")
                    if showsJob {
                        Button { showDetails = true } label: {
                            Image(systemName: "briefcase")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(JobBridgeTheme.accent)
                                .frame(width: 28, height: 28)
                                .background(JobBridgeTheme.accent.opacity(0.08), in: .circle)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Jobdetails ansehen")
                        .accessibilityIdentifier("chat.jobDetails")
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .sharedBackgroundVisibility(.hidden)
            #if os(iOS)
            if writable {
                ToolbarItem(placement: .topBarTrailing) {
                    chatGestureButton("phone.fill", title: "Audioanruf starten", alternate: "Videoanruf starten") {
                        Task { await beginCall("audio") }
                    } hold: { showVideoAction = true }
                    .confirmationDialog("Anruf starten",isPresented:$showVideoAction) {
                        Button("Videoanruf starten") { Task { await beginCall("video") } }
                        Button("Abbrechen", role:.cancel) {}
                    }
                    .accessibilityIdentifier("chat.call")
                }.sharedBackgroundVisibility(.hidden)
            }
            #endif
        }
        .navigationDestination(isPresented: $showContact) { ChatPartnerProfile(conversation: conversation) }
        .navigationDestination(isPresented: $showDetails) {
            ChatDetailsView(conversation: conversation,userID: userID) { changed = true; Task { await refreshAccess(); await refresh() } }
        }
        .alert("Nachricht für beide löschen?", isPresented: Binding(get: { deleting != nil },set: { if !$0 { deleting = nil } }),
               presenting: deleting) { item in
            Button("Löschen",role: .destructive) { Task { await deleteMessage(item) } }; Button("Abbrechen",role: .cancel) {}
        } message: { _ in Text("Im Verlauf bleibt ein Hinweis auf die gelöschte Nachricht.") }
        .alert("Anruf",isPresented: Binding(get: { callInfo != nil },set: { if !$0 { callInfo=nil } })) {
            Button("OK") {}
        } message: { Text(callInfo ?? "") }
        .task(id: writable && scenePhase == .active) {
            guard writable, scenePhase == .active else { return }
            while !Task.isCancelled {
                await typing.watch(conversation, user: userID)
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
            }
        }
        .task(id: photoItem) {
            guard let item = photoItem else { return }
            loadingPhoto=true
            defer { if !Task.isCancelled { loadingPhoto=false } }
            do {
                let value=try await item.loadTransferable(type:ChatPhotoAttachment.self)
                guard !Task.isCancelled, writable else { return }
                photo = value
                if value == nil { sendError="Das Foto konnte nicht geladen werden." } else { sendError=nil }
            } catch { if !Task.isCancelled { sendError="Das Foto konnte nicht geladen werden." } }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                async let history: Void = refresh()
                async let callEvents: Void = callHistory.refresh(conversation.id)
                await refreshAccess()
                _ = await (history, callEvents)
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await data.observeMessages(in: conversation) { row in
                if let row, messages.contains(where: { $0.id == row.id }) { merge([row]) }
                await refresh()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { savedDraft.save(draft) }
            #if os(iOS)
            if phase == .active { JobBridgeNotifications.shared.removeVisibleChatNotifications() }
            #endif
        }
        #if os(iOS)
        .onAppear { JobBridgeNotifications.shared.chatVisible(conversation, visible: true) }
        .onDisappear { JobBridgeNotifications.shared.chatVisible(conversation, visible: false) }
        #endif
        .onDisappear {
            typing.stop()
            savedDraft.save(draft)
            if changed { onChange() }
        }
    }

    private static func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Heute" }
        if Calendar.current.isDateInYesterday(date) { return "Gestern" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private var nameWidth: CGFloat {
        // Leave the native back button and the call action their own hit targets.
        let chrome: CGFloat = 88
        let photo: CGFloat = typeSize.isAccessibilitySize ? 0 : 40
        let actions: CGFloat = (showsJob ? 46 : 0) + (writable ? 54 : 0)
        return min(300, max(52, viewportWidth - chrome - photo - actions))
    }

    private var contactPlacement: ToolbarItemPlacement {
        #if os(iOS) || os(visionOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }

    private var showsJob: Bool {
        guard !conversation.isDirect else { return false }
        return writable && activity?.active == true && activity?.job != nil
    }

    private var composer: some View {
        VStack(spacing: 5) {
            if let photo {
                HStack(spacing: 10) {
                    if let preview=photo.thumbnail {
                        Image(decorative:preview,scale:1).resizable().scaledToFill().frame(width:44,height:44).clipShape(.rect(cornerRadius:7))
                    }
                    Text("Foto zum Senden").font(.footnote); Spacer()
                    Button("Entfernen",systemImage:"xmark.circle.fill") { self.photo=nil; photoItem=nil }
                        .labelStyle(.iconOnly).frame(minWidth:44,minHeight:44).disabled(sending)
                }.padding(.horizontal,12)
            }
            HStack(alignment: .bottom, spacing: 7) {
                chatGestureButton("plus", title: "Chat-Aktionen", alternate: "Fotos auswählen") { showActions = true } hold: { showPhotos = true }
                    .accessibilityIdentifier("chat.photo").disabled(sending || loadingPhoto)
                    .popover(isPresented: $showActions, arrowEdge:.bottom) {
                        VStack(alignment:.leading,spacing:4) {
                            PhotosPicker(selection:$photoItem, matching:.images, preferredItemEncoding:.compatible) {
                                Label("Fotos", systemImage:"photo.on.rectangle").frame(minHeight: 44)
                            }
                            Button { planning = true } label: { Label("Telefonat planen", systemImage:"calendar.badge.clock").frame(minHeight:44) }
                        }
                        .buttonStyle(.borderless).padding(12)
                        .presentationCompactAdaptation(.popover)
                        .sheet(isPresented: $planning, onDismiss: { showActions = false }) {
                            ChatPlanCallSheet(thread: conversation.id) {
                                await callHistory.refresh(conversation.id); await refresh(); changed = true
                            }.presentationDetents([.medium, .large])
                        }
                    }
                    .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images, preferredItemEncoding: .compatible)
                    .onChange(of: photoItem) { _, value in if value != nil { showActions = false } }

                TextField(photo == nil ? "Nachricht" : "Bildunterschrift", text: Binding(get: { draft }, set: { value in
                    draft = value
                    typing.changed(value)
                }), axis: .vertical)
                    .focused($draftFocused)
                    .onChange(of: draftFocused) { _, focused in if !focused { typing.stop() } }
                    .accessibilityIdentifier("chat.draft").accessibilityLabel(photo == nil ? "Nachricht" : "Bildunterschrift")
                    .font(.body).lineLimit(1...5).textFieldStyle(.plain)
                    .padding(.leading, 15).padding(.trailing, 48).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                    .overlay(alignment: .bottomTrailing) { sendControl }
            }
        }
    }

    private func chatGestureButton(_ symbol: String, title: String, alternate: String,
                                   tap: @escaping () -> Void, hold: @escaping () -> Void) -> some View {
        Image(systemName: symbol).font(.body.weight(.semibold))
            .foregroundStyle(JobBridgeTheme.buttonBlue)
            .frame(width: 44, height: 44).contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
            .gesture(LongPressGesture(minimumDuration: 0.45).exclusively(before: TapGesture()).onEnded { value in
                switch value { case .first: hold(); case .second: tap() }
            })
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(title).accessibilityAction { tap() }
            .accessibilityAction(named: Text(verbatim: alternate)) { hold() }
    }

    private var sendControl: some View {
        let visible = canSend || sending
        return Button {
            typing.stop()
            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { if let photo { await sendPhoto(photo) } else { _ = await submit(text, fromDraft: true) } }
        } label: {
            ZStack {
                Circle().fill(JobBridgeTheme.buttonBlue)
                if sending { ProgressView().tint(.white).controlSize(.small) }
                else { Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.white) }
            }
            .frame(width: 34,height: 34).frame(width: 44,height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(sending || !visible)
        .allowsHitTesting(visible)
        .accessibilityLabel("Nachricht senden").accessibilityIdentifier("chat.send")
        .opacity(visible ? 1 : 0).scaleEffect(visible || reduceMotion ? 1 : 0.9)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: visible)
        .accessibilityHidden(!visible)
    }

    private func beginCall(_ kind: String) async {
        switch await calls.availability(conversation.id) {
        case "available": await calls.start(conversation, kind:kind)
        case "legacy" where kind == "audio": await calls.start(conversation, legacy:true)
        case "legacy": callInfo = "Für Video braucht dein Kontakt die aktuelle App."
        case "unknown": callInfo = "Dieser Kontakt nutzt die App noch nicht."
        case "offline": callInfo = "Kontakt gerade nicht erreichbar."
        default: callInfo = "Anrufe sind gerade nicht verfügbar."
        }
    }

    private func refreshAccess() async {
        let current: Bool?
        if conversation.isDirect {
            current = try? await ChatActivityService.directAccess(conversation.id).can_write
        } else if let detail = try? await ChatActivityService.activity(conversation.id) {
            activity = detail
            current = detail.active
        } else {
            current = try? await data.writable(conversation.id)
        }
        guard !Task.isCancelled else { return }
        if let current, current != writable {
            writable=current; changed=true
            if !current { photo=nil; photoItem=nil }
        }
    }

    private func deleteMessage(_ item: MemberMessage) async {
        do {
            let result=try await ChatActivityService.mutate(conversation.isDirect ? "chat_direct_delete" : "chat_delete_own_message",["p_message_id":item.id.uuidString])
            if let message=result.message { refreshTicket=UUID(); merge([message]) }
            changed=true; sendError=nil
        } catch { sendError="Die Nachricht konnte nicht gelöscht werden. Versuche es erneut." }
    }

    private func sendPhoto(_ value: ChatPhotoAttachment) async {
        guard writable, !sending else { return }
        let caption=draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard caption.unicodeScalars.count <= 1198 else { sendError="Die Bildunterschrift darf höchstens 1.198 Zeichen lang sein."; return }
        sending=true; defer { sending=false }
        do {
            let direct = conversation.isDirect
            let result = try await ChatActivityService.mutate(direct ? "chat_direct_send" : "chat_send_photo", [
                (direct ? "p_thread" : "p_application_id"): conversation.id.uuidString,
                "p_client_nonce": value.id.uuidString, "p_jpeg": value.jpeg.base64EncodedString(),
                (direct ? "p_content" : "p_caption"): caption
            ])
            guard let message=result.message else { throw ConversationError(reason:"Das Foto wurde nicht bestätigt.") }
            refreshTicket=UUID(); merge([message]); changed=true; initial=false; photo=nil; photoItem=nil; sendError=nil
            if draft.trimmingCharacters(in:.whitespacesAndNewlines)==caption { draft=""; savedDraft.save("") }
        } catch { sendError=(error as? ConversationError)?.reason ?? "Das Foto konnte nicht gesendet werden. Du kannst es erneut versuchen." }
    }

    private func refresh() async {
        let ticket = UUID()
        refreshTicket = ticket
        do {
            let recent = try await data.messages(in: conversation)
            guard !Task.isCancelled, refreshTicket == ticket else { return }
            let overlap = !Set(messages.map(\.id)).isDisjoint(with: recent.map(\.id))
            if !overlap || recent.count < JobBridgeMemberData.pageSize {
                messages = recent.reversed()
                canLoadOlder = recent.count == JobBridgeMemberData.pageSize
            } else {
                merge(recent)
            }
            loadFailed = false
            if let incoming = recent.first(where: { $0.senderID != userID && $0.readAt == nil }),
               incoming.id != lastAcknowledged, !Task.isCancelled,
               (try? await data.markRead(conversation)) == true {
                lastAcknowledged = incoming.id
                changed = true
            }
        } catch {
            if !Task.isCancelled, refreshTicket == ticket { loadFailed = true }
        }
        if !Task.isCancelled { initial = false }
    }

    private func loadOlder() async {
        guard !loadingOlder, let first = messages.first else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        do {
            let older = try await data.messages(in: conversation, before: first)
            guard !Task.isCancelled else { return }
            merge(older)
            canLoadOlder = older.count == JobBridgeMemberData.pageSize
            loadFailed = false
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    private func merge(_ page: [MemberMessage]) {
        var byID = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) })
        for item in page { byID[item.id] = item }
        messages = byID.values.sorted {
            ($0.date ?? .distantPast, $0.id.uuidString) < ($1.date ?? .distantPast, $1.id.uuidString)
        }
    }

    private func submit(_ text: String, fromDraft: Bool) async -> Bool {
        guard writable, !sending, !text.isEmpty else { return false }
        guard text.unicodeScalars.count <= 1200 else {
            sendError = "Die Nachricht darf höchstens 1.200 Zeichen lang sein."
            return false
        }
        if pendingText != text { pendingText = text; nonce = UUID() }
        sending = true
        defer { sending = false }
        do {
            let result = try await data.send(text, in: conversation, nonce: nonce)
            refreshTicket = UUID()
            merge([result])
            initial = false
            if fromDraft, draft.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                draft = ""
                savedDraft.save("")
            }
            pendingText = nil
            sendError = nil
            changed = true
            return true
        } catch {
            sendError = (error as? ConversationError)?.reason ?? "Senden fehlgeschlagen. Versuche es erneut."
            await refreshAccess()
            return false
        }
    }
}
