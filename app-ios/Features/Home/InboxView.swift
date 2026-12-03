import SwiftUI

struct InboxView: View {
    let userID: UUID
    let inboxRevision: Int
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @State private var items: [MemberConversation] = []
    @State private var loaded = false
    @State private var failed = false
    @State private var request = UUID()
    @State private var query = ""
    @State private var archiveQuery = ""
    @State private var archive = false
    @State private var composing = false
    @State private var picked: MemberConversation?
    @Binding var selected: MemberConversation?
    @State private var selectedArchived: MemberConversation?
    @State private var deletion: MemberConversation?
    @AppStorage private var localData: Data

    init(userID: UUID, inboxRevision: Int = 0, selected: Binding<MemberConversation?>) {
        self._selected = selected
        self.userID = userID
        self.inboxRevision = inboxRevision
        _localData = AppStorage(wrappedValue: Data(), ChatLocalState.key(userID))
    }

    private var local: ChatLocalState { ChatLocalState(data: localData) }

    var body: some View {
        listing(archived: false, search: $query)
            .jobBridgeFeedHeader("Chats") {
                Button { composing = true } label: {
                    Image(systemName: "plus").font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(JobBridgeTheme.buttonBlue)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Neue Nachricht").accessibilityIdentifier("inbox.compose")
            }
            .navigationDestination(isPresented: $archive) {
                listing(archived: true, search: $archiveQuery)
                    .navigationTitle("Archiviert")
                    #if os(iOS) || os(visionOS)
                    .toolbar(.visible, for: .navigationBar)
                    #endif
                    .navigationDestination(item: $selectedArchived, destination: thread)
            }
            .navigationDestination(item: $selected, destination: thread)
            .sheet(isPresented: $composing, onDismiss: {
                if let picked { selected = picked; self.picked = nil }
            }) {
                ChatRecipientPicker { picked = $0; composing = false }
            }
            .alert("Chat für mich löschen?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
                   presenting: deletion) { conversation in
                Button("Für mich löschen", role: .destructive) {
                    ChatDraft(owner: userID, conversation: conversation.id).save("")
                    change { $0.deleted[conversation.id] = conversation.lastMessageAt ?? conversation.lastActivity ?? Date.now }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { _ in
                Text("Der bisherige Verlauf wird auf diesem Gerät ausgeblendet. Die andere Person behält ihre Nachrichten.")
            }
            .task(id: inboxRevision) { await reload() }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                if loaded { await reload() }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(15)) } catch { return }
                    if selected == nil, selectedArchived == nil, !composing { await reload(firstPageOnly: loaded && !failed) }
                }
            }
    }

    private func thread(_ conversation: MemberConversation) -> some View {
        ConversationView(conversation: conversation, userID: userID) { Task { await reload() } }
            .id(conversation.id)
    }

    private func listing(archived: Bool, search: Binding<String>) -> some View {
        let state = local
        let rows = items.filter { state.visible($0) && state.archived($0) == archived }
        let term = search.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = term.isEmpty ? rows : rows.filter {
            $0.title.localizedStandardContains(term) || $0.partner?.localizedStandardContains(term) == true
        }
        return List {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Suchen", text: search).textFieldStyle(.plain)
                    .autocorrectionDisabled().accessibilityLabel("Nach Name oder Job suchen")
                if !search.wrappedValue.isEmpty {
                    Button { search.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("Suche löschen").buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .background(.quaternary.opacity(0.65), in: .capsule)
            .listRowInsets(.init(top: 4, leading: 18, bottom: 10, trailing: 18)).listRowSeparator(.hidden)

            if !archived {
                Button { archiveQuery = ""; archive = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "archivebox").frame(width: 50)
                        Text("Archiviert").font(.body.weight(.semibold))
                        Spacer()
                        let unread = items.filter { state.visible($0) && state.archived($0) }.reduce(0) { $0 + $1.unread }
                        if unread > 0 { Text(unread, format: .number).font(.subheadline.bold()).foregroundStyle(JobBridgeTheme.accent) }
                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityIdentifier("inbox.archive")
                .listRowInsets(.init(top: 0, leading: 18, bottom: 0, trailing: 18))
                .listRowSeparator(.hidden)
                .overlay(alignment: .bottom) { rowSeparator }
            }
            ForEach(visible) { conversation in
                Button {
                    if archived { selectedArchived = conversation } else { selected = conversation }
                } label: {
                    ChatRecipientRow(conversation: conversation, showsPreview: true)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conversation." + conversation.id.uuidString.lowercased())
                .listRowInsets(.init(top: 0, leading: 18, bottom: 0, trailing: 18))
                .listRowSeparator(.hidden)
                .overlay(alignment: .bottom) { rowSeparator }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("Löschen", systemImage: "trash", role: .destructive) { deletion = conversation }
                    Button(archived ? "Zurück in Chats" : "Archivieren", systemImage: archived ? "tray.and.arrow.up" : "archivebox") {
                        change { $0.archiveOverrides[conversation.id] = !archived }
                    }.tint(JobBridgeTheme.buttonBlue)
                }
            }
            if visible.isEmpty && !failed {
                Group {
                    if !loaded { ProgressView().frame(maxWidth: .infinity) }
                    else if !term.isEmpty { ContentUnavailableView.search(text: term) }
                    else {
                        ContentUnavailableView(archived ? "Dein Archiv ist leer" : "Noch keine Chats",
                                               systemImage: archived ? "archivebox" : "bubble.left.and.bubble.right",
                                               description: Text(archived ? "Beendete und archivierte Gespräche findest du hier." : "Hier erscheinen deine Gespräche mit Kontakten und zu Jobs."))
                    }
                }
                .padding(.top, 28).listRowSeparator(.hidden)
            }
            if failed {
                Button("Chats erneut laden") { Task { await reload() } }.listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await reload() }
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
    }

    private var rowSeparator: some View {
        Rectangle().fill(.separator)
            .frame(height: 1 / max(displayScale, 1)).padding(.leading, 64)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func change(_ update: (inout ChatLocalState) -> Void) {
        var next = local
        update(&next)
        if let encoded = try? JSONEncoder().encode(next) { withAnimation(.default) { localData = encoded } }
    }

    private func reload(firstPageOnly: Bool = false) async {
        let ticket = UUID()
        request = ticket
        var fetched: [MemberConversation] = []
        do {
            var offset = 0
            while true {
                let limit = JobBridgeMemberData.pageSize
                let pageOffset = offset
                async let applicationPage = JobBridgeMemberData().conversations(offset: pageOffset)
                async let personalPage = ChatActivityService.directInbox(offset: pageOffset, limit: limit)
                let (jobs, contacts) = try await (applicationPage, personalPage)
                guard !Task.isCancelled, ticket == request else { return }
                fetched += jobs + contacts
                offset += limit
                if max(jobs.count, contacts.count) < limit { break }
                if firstPageOnly {
                    let front = Set(fetched.map(\.id))
                    fetched += items.filter { !front.contains($0.id) }
                    break
                }
                if !loaded && offset == JobBridgeMemberData.pageSize { items = fetched }
            }
            var known = Set<UUID>()
            items = fetched.filter { known.insert($0.id).inserted }.sorted {
                let left = $0.lastActivity ?? .distantPast, right = $1.lastActivity ?? .distantPast
                return left == right ? $0.id.uuidString < $1.id.uuidString : left > right
            }
            failed = false
            loaded = true
        } catch {
            if !Task.isCancelled, request == ticket { failed = true }
        }
    }
}

struct ChatLocalState: Codable {
    var archiveOverrides: [UUID: Bool] = [:]
    var deleted: [UUID: Date] = [:]

    init(data: Data) {
        if let stored = try? JSONDecoder().decode(Self.self, from: data) { self = stored }
    }

    static func key(_ owner: UUID) -> String { "jobbridge.chats." + owner.uuidString }
    func archived(_ row: MemberConversation) -> Bool { archiveOverrides[row.id] ?? !row.canWrite }
    func visible(_ row: MemberConversation) -> Bool {
        guard let cutoff = deleted[row.id] else { return true }
        return row.lastMessageAt.map { $0 > cutoff } ?? false
    }
}
