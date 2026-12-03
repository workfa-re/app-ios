import SwiftUI

struct ChatAvatar: View {
    let conversation: MemberConversation
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(JobBridgeTheme.accent.opacity(0.12))
            let initials = (conversation.partner ?? "").split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
            if initials.isEmpty { Image(systemName: "person.fill").foregroundStyle(.secondary) }
            else { Text(verbatim: initials.uppercased()).font(.system(size: size * 0.34, weight: .semibold)).foregroundStyle(JobBridgeTheme.accent) }
            if let url = conversation.avatarURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
        .frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
    }
}

struct ChatRecipientRow: View {
    let conversation: MemberConversation
    let showsPreview: Bool
    @ScaledMetric(relativeTo: .caption) private var jobSymbolSize: CGFloat = 14

    var body: some View {
        HStack(spacing: 12) {
            ChatAvatar(conversation: conversation, size: showsPreview ? 50 : 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    Text(verbatim: conversation.partner ?? "Kontakt")
                        .font(showsPreview ? .headline : .body.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    if showsPreview && !conversation.isDirect && conversation.canWrite {
                        Image(systemName: "briefcase")
                            .resizable().scaledToFit().fontWeight(.medium)
                            .frame(width: jobSymbolSize, height: jobSymbolSize)
                            .foregroundStyle(JobBridgeTheme.accent)
                            .accessibilityLabel("Jobchat, " + conversation.title)
                            .accessibilityIdentifier("inbox.jobIcon")
                    }
                    Spacer(minLength: 4)
                    if showsPreview, let date = conversation.lastMessageAt ?? conversation.lastActivity {
                        Text(verbatim: Self.timestamp(date)).font(.subheadline)
                            .foregroundStyle(conversation.unread > 0 ? JobBridgeTheme.accent : .secondary)
                    }
                }
                if showsPreview {
                    HStack(alignment: .top, spacing: 8) {
                        Text(verbatim: conversation.preview.map(ChatSharedLink.preview) ?? "")
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if conversation.unread > 0 {
                            Text(conversation.unread, format: .number).font(.caption.bold()).monospacedDigit()
                                .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22)
                                .foregroundStyle(.white).background(JobBridgeTheme.buttonBlue, in: .capsule)
                                .accessibilityLabel("\(conversation.unread) ungelesen")
                        }
                    }
                }
            }
        }
        .padding(.vertical, showsPreview ? 10 : 2).frame(minHeight: showsPreview ? 72 : 44).accessibilityElement(children: .combine)
    }

    private static func timestamp(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return "Gestern" }
        return date.formatted(.dateTime.day().month())
    }
}

struct ChatRecipientPicker: View {
    let choose: (MemberConversation) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var contacts: [ChatSavedContact] = []
    @State private var adding = false
    @State private var opening: UUID?
    @State private var search = ""
    @State private var loading = true
    @State private var failed = false
    @State private var notice: String?

    private var visible: [ChatSavedContact] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? contacts : contacts.filter { $0.name.localizedStandardContains(term) }
    }

    var body: some View {
        NavigationStack {
            List {
                Button { adding = true } label: { Label("Kontakt hinzufügen", systemImage: "person.badge.plus") }
                if loading { ProgressView("Kontakte laden") }
                else if failed { Button("Kontakte erneut laden") { Task { await load() } } }
                else if contacts.isEmpty {
                    Text("Speichere eine Person über ihr Profil im Chat.").font(.subheadline).foregroundStyle(.secondary)
                } else if visible.isEmpty { ContentUnavailableView.search(text: search) }
                else {
                    ForEach(visible) { contact in
                        Button {
                            guard opening == nil else { return }
                            opening = contact.id
                            Task {
                                defer { opening = nil }
                                do { choose(try await ChatActivityService.conversation(for: contact)) }
                                catch { if !Task.isCancelled { notice = "Das Gespräch konnte nicht geöffnet werden. Versuche es erneut." } }
                            }
                        } label: {
                            HStack {
                                ChatRecipientRow(conversation: contact.identity, showsPreview: false)
                                if opening == contact.id { ProgressView() }
                            }
                        }.buttonStyle(.plain).disabled(opening != nil)
                            .listRowInsets(.init(top: 2, leading: 16, bottom: 2, trailing: 16))
                    }
                }
            }
            .searchable(text: $search, prompt: "Kontakte suchen")
            .navigationTitle("Meine Kontakte")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Schließen", systemImage: "xmark") { dismiss() } } }
            .navigationDestination(isPresented: $adding) {
                AddChatContact(savedIDs: Set(contacts.map(\.id))) {
                    adding = false
                    Task { await load() }
                }
            }
            .alert("Kontakte", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK") {}
            } message: { Text(notice ?? "") }
            .task { await load() }
        }
        .presentationDragIndicator(.visible)
    }

    private func load() async {
        defer { loading = false }
        do { contacts = try await ChatActivityService.contacts(); failed = false }
        catch { if !Task.isCancelled { failed = true } }
    }
}

private struct AddChatContact: View {
    let savedIDs: Set<UUID>
    let onSave: () -> Void
    @State private var people: [MemberConversation] = []
    @State private var loading = true
    @State private var error: String?
    @State private var saving = false
    var body: some View {
        List {
            if loading { ProgressView("Personen laden") }
            else if let error {
                Text(error).foregroundStyle(.secondary)
                Button("Erneut laden") { Task { await load() } }
            } else if people.isEmpty {
                ContentUnavailableView("Keine weiteren Kontakte", systemImage: "person.crop.circle",
                    description: Text("Du kannst eine Person auch direkt in ihrem Chatprofil speichern."))
            } else {
                Section("Person auswählen") {
                    ForEach(people) { person in
                        Button { Task { await save(person) } } label: {
                            ChatRecipientRow(conversation: person, showsPreview: false)
                        }
                        .buttonStyle(.plain).disabled(saving)
                        .listRowInsets(.init(top: 2, leading: 16, bottom: 2, trailing: 16))
                    }
                }
            }
        }.navigationTitle("Kontakt hinzufügen").task { await load() }
    }

    private func save(_ person: MemberConversation) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await ChatActivityService.saveContact(person.id, save: true)
            onSave()
        } catch {
            if !Task.isCancelled { self.error = "Der Kontakt konnte nicht gespeichert werden." }
        }
    }

    private func load() async {
        loading = true; defer { loading = false }
        do {
            let threads = try await JobBridgeMemberData().writableConversations()
            var seen = savedIDs
            people = threads.filter { row in
                guard let id = row.partnerID else { return false }
                return seen.insert(id).inserted
            }.sorted { ($0.partner ?? "").localizedStandardCompare($1.partner ?? "") == .orderedAscending }
            error = nil
        } catch { if !Task.isCancelled { self.error = "Personen konnten nicht geladen werden." } }
    }
}
