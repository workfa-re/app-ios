import SwiftUI

struct ChatPartnerProfile: View {
    let conversation: MemberConversation
    @EnvironmentObject private var session: JobBridgeSessionStore

    @State private var person: ChatPerson?
    @State private var saved: Bool?
    @State private var blocked: Bool?
    @State private var saving = false
    @State private var confirmRemoval = false
    @State private var confirmBlock = false
    @State private var loadFailed = false
    @State private var notice: String?
    @ScaledMetric(relativeTo: .title) private var portraitSize: CGFloat = 88

    private var name: String { person?.name ?? conversation.partner ?? "Kontakt" }
    private var identity: MemberConversation {
        MemberConversation(id: conversation.id, title: "", partner: name, preview: nil, unread: 0,
                           canWrite: false, avatarURL: ChatActivityService.avatar(person?.avatar_url) ?? conversation.avatarURL)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 16) {
                    ProfileIdentityHeading(name: name, role: person?.role, city: person?.city) {
                        ProfilePortraitButton(url: identity.avatarURL, name: name) {
                            ChatAvatar(conversation: identity, size: min(112, portraitSize))
                        }
                    }
                    contactButton
                }
                if let person {
                    info(person.company_name?.isEmpty == false && person.account_type == "job_provider" ? "Über das Unternehmen" : "Über mich", person.bio)
                    if person.account_type == "job_provider" {
                        JobProviderOffersSection(providerID: person.profile_id)
                    }
                    if person.account_type == "job_seeker" {
                        info("Fähigkeiten", person.skills)
                        info("Interessen", person.interests)
                    }
                }
                #if os(iOS)
                ChatMuteToggle(conversation: conversation)
                #endif
                if loadFailed {
                    Button("Kontaktinfo erneut laden", systemImage: "arrow.clockwise") { Task { await load() } }
                }
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 32)
            .frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .background(JobBridgeTheme.canvas.ignoresSafeArea())
        .navigationTitle("Kontaktinfo")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if let blocked, conversation.isDirect {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(blocked ? "Direktnachrichten erlauben" : "Direktnachrichten sperren", systemImage: "hand.raised") {
                            if blocked { Task { await updateBlock(false) } } else { confirmBlock = true }
                        }
                    } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Kontaktoptionen")
                }
            }
        }
        .task(id: [conversation.id, session.userID]) { await load() }
        .confirmationDialog("Kontakt entfernen?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Aus meinen Kontakten entfernen", role: .destructive) { Task { await setSaved(false) } }
            Button("Abbrechen", role: .cancel) {}
        }
        .confirmationDialog("Direktnachrichten sperren?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Sperren", role: .destructive) { Task { await updateBlock(true) } }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text("In diesem persönlichen Chat können dann keine neuen Nachrichten oder Anrufe eingehen.") }
        .alert("Kontakt", isPresented: Binding(get: { notice != nil },set: { if !$0 { notice = nil } })) {
            Button("OK") {}
        } message: { Text(notice ?? "") }
    }

    @ViewBuilder private var contactButton: some View {
        if saved == true {
            Button { confirmRemoval = true } label: {
                Label("Gespeichert", systemImage: "checkmark").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 8).frame(minHeight: 34)
            }.buttonStyle(.glass).disabled(saving).accessibilityHint("Kontakt verwalten")
        } else if saved == false {
            Button { Task { await setSaved(true) } } label: {
                Label("Kontakt speichern", systemImage: "person.badge.plus")
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 8).frame(minHeight: 34)
            }.buttonStyle(.glassProminent).tint(JobBridgeTheme.buttonBlue).disabled(saving)
        } else if !loadFailed {
            ProgressView().frame(minHeight: 44).accessibilityLabel("Kontakt wird geladen")
        }
    }

    @ViewBuilder private func info(_ title: String, _ value: String?) -> some View {
        if let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: value).font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() async {
        person = nil
        saved = nil
        blocked = nil
        loadFailed = false
        guard let owner = session.userID else { return }
        do {
            async let partner = ChatActivityService.person(conversation)
            async let contacts = ChatActivityService.contacts()
            let profile = try await partner
            guard !Task.isCancelled, session.userID == owner else { return }
            person = profile
            let isSaved = try await contacts.contains { $0.id == profile.profile_id }
            let isBlocked = conversation.isDirect ? try await ChatActivityService.directAccess(conversation.id).i_block : nil
            guard !Task.isCancelled, session.userID == owner else { return }
            saved = isSaved
            blocked = isBlocked
        } catch { if !Task.isCancelled, session.userID == owner { loadFailed = true } }
    }

    private func setSaved(_ value: Bool) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do { try await ChatActivityService.saveContact(conversation.id, save: value); saved = value }
        catch { notice = "Der Kontakt konnte nicht aktualisiert werden." }
    }

    private func updateBlock(_ value: Bool) async {
        do {
            try await ChatActivityService.setDirectBlock(conversation.id, blocked: value)
            blocked = value
        } catch { notice = "Die Änderung konnte nicht gespeichert werden." }
    }
}
