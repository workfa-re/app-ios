import SwiftUI
import Supabase

struct MemberProfileView: View {
    let photo: CGImage?
    @EnvironmentObject private var session: JobBridgeSessionStore
    private struct EditorInput: Identifiable {
        let id: UUID
        let profile: MemberProfile
    }
    @State private var editing: EditorInput?
    @State private var signOutError = false

    var body: some View {
        MemberProfilePage {
            if let profile = session.profile, let owner = session.userID {
                let identity = PublicMemberIdentity(id: owner, profile: profile, imageURL: session.avatarURL)
                VStack(alignment: .leading, spacing: 16) {
                    MemberIdentityHeading(identity: identity, photo: photo)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { actions(for: identity, profile: profile) }
                        VStack(alignment: .leading, spacing: 8) { actions(for: identity, profile: profile) }
                    }
                }
                MemberPublicSections(identity: identity)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Nur für dich").font(.headline).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        NavigationLink { MemberPrivateDetails() } label: {
                            accountRow("Persönliche Angaben", image: "person.text.rectangle")
                        }
                        .accessibilityIdentifier("profile.private")
                        Divider().padding(.leading, 50)
                        NavigationLink { MemberFamilyView() } label: {
                            accountRow("Familie", image: "person.2")
                        }
                        .accessibilityIdentifier("profile.family")
                    }
                    .buttonStyle(.plain)
                    .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 16))
                }
            } else if session.profileUnavailable {
                Button("Profil erneut laden") { Task { await session.loadProfile() } }
            } else { ProgressView().accessibilityLabel("Profil wird geladen") }
            Button(role: .destructive) {
                Task { do { try await session.signOut() } catch { signOutError = true } }
            } label: { Text(session.isSigningOut ? "Abmeldung läuft" : "Ausloggen").frame(minHeight: 44) }
                .disabled(session.isSigningOut).accessibilityIdentifier("account.logout")
        }
        .sheet(item: $editing) { input in
            MemberProfileEditor(profile: input.profile, owner: input.id)
        }
        .alert("Abmeldung fehlgeschlagen", isPresented: $signOutError) { Button("OK") {} }
        message: { Text("Versuche es gleich noch einmal.") }
    }

    @ViewBuilder private func actions(for identity: PublicMemberIdentity, profile: MemberProfile) -> some View {
        Button { editing = EditorInput(id: identity.id, profile: profile) } label: {
            Label("Bearbeiten", systemImage: "pencil").foregroundStyle(.white)
        }
        .buttonStyle(.borderedProminent).tint(JobBridgeTheme.buttonBlue)
        .controlSize(.large).accessibilityIdentifier("profile.edit")
        NavigationLink {
            MemberPublicPreview(identity: identity, photo: photo)
        } label: { Label("Vorschau", systemImage: "eye") }
            .buttonStyle(.bordered).controlSize(.large)
            .accessibilityLabel("Öffentliche Profilvorschau").accessibilityIdentifier("profile.preview")
    }

    private func accountRow(_ title: LocalizedStringKey, image: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: image).frame(width: 22).foregroundStyle(JobBridgeTheme.accent)
            Text(title)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
        }.padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 50).contentShape(.rect)
    }
}

private struct MemberPrivateDetails: View {
    @EnvironmentObject private var session: JobBridgeSessionStore

    var body: some View {
        List {
            if let profile = session.profile {
                let street = [profile.street, profile.houseNumber].compactMap { $0?.nonEmpty }.joined(separator: " ")
                let city = [profile.zip, profile.city].compactMap { $0?.nonEmpty }.joined(separator: " ")
                if let address = [street, city].filter({ !$0.isEmpty }).joined(separator: "\n").nonEmpty {
                    Section("Anschrift") { Text(verbatim: address).textSelection(.enabled) }
                }
                if let email = session.email { Section("E-Mail") { Text(verbatim: email).textSelection(.enabled) } }
                if let availability = profile.availability?.nonEmpty {
                    Section("Verfügbarkeit") { Text(verbatim: availability).textSelection(.enabled) }
                }
            }
        }
        .navigationTitle("Persönliche Angaben")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        #endif
    }
}

private extension String {
    var nonEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

// The preview holds only fields visible on public role profiles.
private struct PublicMemberIdentity {
    let id: UUID
    let name: String
    let role: String?
    let city: String?
    let photoURL: URL?
    let bio, skills, interests: String?
    let isProvider, verified: Bool
    let aboutTitle: String
    let joined: Date?

    init(id: UUID, profile: MemberProfile, imageURL: URL?) {
        self.id = id
        isProvider = profile.isProvider
        let company = isProvider && profile.providerKind == "company"
        name = (company ? profile.companyName?.nonEmpty : nil) ?? profile.fullName?.nonEmpty ?? "JobBridge-Mitglied"
        let isSeeker = profile.accountType == "job_seeker"
        role = company ? "Unternehmen" : isProvider ? "Jobanbieter" : isSeeker ? "Jobsuchend" : nil
        aboutTitle = company ? "Über das Unternehmen" : "Über mich"
        city = profile.city?.nonEmpty
        photoURL = imageURL
        bio = profile.bio?.nonEmpty
        skills = isSeeker ? profile.skills?.nonEmpty : nil
        interests = isSeeker ? profile.interests?.nonEmpty : nil
        verified = isProvider && profile.verification == "verified"
        joined = profile.joined
    }
}

struct ProfileIdentityHeading<Portrait: View>: View {
    let name: String
    let role: String?
    let city: String?
    @ViewBuilder let portrait: (_ size: CGFloat) -> Portrait
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let accessible = dynamicTypeSize.isAccessibilitySize
        let layout = accessible
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            portrait(76)
                .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                let subtitle = [role, city].compactMap { $0?.nonEmpty }.joined(separator: " · ")
                if !subtitle.isEmpty { Text(verbatim: subtitle).font(.subheadline).foregroundStyle(.secondary) }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "star").accessibilityHidden(true)
                    Text("Keine öffentlichen Bewertungen")
                }.font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MemberIdentityHeading: View {
    let identity: PublicMemberIdentity
    let photo: CGImage?

    var body: some View {
        ProfileIdentityHeading(name: identity.name, role: identity.role, city: identity.city) { size in
            ProfilePortraitButton(url: identity.photoURL, name: identity.name) {
                Circle().fill(JobBridgeTheme.fieldSurface)
                    .frame(width: size, height: size)
                    .overlay {
                        if let photo {
                            Image(decorative: photo, scale: 1).resizable().scaledToFill()
                        } else {
                            let initials = identity.name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
                            Text(verbatim: String(initials).uppercased())
                                .font(.system(size: size * 0.34, weight: .semibold)).foregroundStyle(JobBridgeTheme.accent)
                        }
                    }
                    .clipShape(.circle).contentShape(.circle)
            }
        }
    }
}

private struct MemberProfilePage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) { content() }
                .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
                .padding(.horizontal, JobBridgeTheme.pageInset)
                .padding(.top, 16).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
        }.background(JobBridgeTheme.canvas.ignoresSafeArea())
    }
}

private struct MemberPublicPreview: View {
    let identity: PublicMemberIdentity
    let photo: CGImage?
    var body: some View {
        MemberProfilePage {
            MemberIdentityHeading(identity: identity, photo: photo)
            if identity.verified { Label("Adresse geprüft", systemImage: "checkmark.shield") }
            MemberPublicSections(identity: identity)
            if let joined = identity.joined {
                LabeledContent("Mitglied seit") { Text(joined, format: .dateTime.month(.wide).year().locale(Locale(identifier: "de_DE"))) }
            }
        }
        .navigationTitle("Öffentliche Vorschau")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        #endif
    }
}

private struct MemberPublicSections: View {
    let identity: PublicMemberIdentity

    var body: some View {
        if let bio = identity.bio {
            section(identity.aboutTitle) { Text(verbatim: bio).textSelection(.enabled) }
        }
        if identity.isProvider { JobProviderOffersSection(providerID: identity.id) }
        if let skills = identity.skills { section("Fähigkeiten") { tags(skills) } }
        if let interests = identity.interests { section("Interessen") { tags(interests) } }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func tags(_ value: String) -> some View {
        Text(verbatim: value.split(separator: ",").compactMap { String($0).nonEmpty }.joined(separator: "  ·  "))
            .textSelection(.enabled)
    }
}

private struct MemberProfileEditor: View {
    private nonisolated struct Updated: Decodable { let id: UUID }
    let profile: MemberProfile
    let owner: UUID
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var bio: String
    @State private var skills: String
    @State private var interests: String
    @State private var availability: String
    @State private var saving = false
    @State private var editingPhoto = false
    @State private var confirmDiscard = false
    @State private var error: String?

    init(profile: MemberProfile, owner: UUID) {
        self.profile = profile; self.owner = owner
        _bio = State(initialValue: profile.bio ?? ""); _skills = State(initialValue: profile.skills ?? "")
        _interests = State(initialValue: profile.interests ?? ""); _availability = State(initialValue: profile.availability ?? "")
    }

    private var changes: [String: AnyJSON] {
        var changed: [String: AnyJSON] = [:]
        func field(_ key: String, _ new: String, _ old: String?) {
            let value = new.trimmingCharacters(in: .whitespacesAndNewlines)
            if value != (old?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") { changed[key] = value.isEmpty ? .null : .string(value) }
        }
        field("bio", bio, profile.bio)
        field("availability_note", availability, profile.availability)
        if profile.accountType == "job_seeker" {
            field("skills", skills, profile.skills)
            field("interests", interests, profile.interests)
        }
        return changed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { editingPhoto = true } label: {
                        HStack(spacing: 12) {
                            MemberEditorPortrait(url: session.avatarURL, name: profile.fullName ?? "")
                            Text("Profilbild ändern").font(.body.weight(.medium))
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("profile.photo.edit")
                    let company = profile.isProvider && profile.providerKind == "company"
                    field(company ? "Über das Unternehmen" : "Über mich",
                          hint: company ? "Was macht dein Unternehmen?" : "Stell dich kurz vor",
                          value: $bio, id: "profile.bio", lines: 2...6)
                    if profile.accountType == "job_seeker" {
                        field("Fähigkeiten", hint: "z. B. Mathe, Englisch", value: $skills, id: "profile.skills")
                        field("Interessen", hint: "z. B. Sport, Gartenarbeit", value: $interests, id: "profile.interests")
                    }
                } header: { Text("Öffentliches Profil") }
                Section {
                    field("Verfügbarkeit", hint: "Wann hast du Zeit?", value: $availability, id: "profile.availability", lines: 2...5)
                } header: { Text("Nur für dich") }
            }
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Profil bearbeiten")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        if changes.isEmpty { dismiss() } else { confirmDiscard = true }
                    } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Abbrechen").disabled(saving).accessibilityIdentifier("profile.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") { Task { await save() } }
                        .disabled(saving || changes.isEmpty).accessibilityIdentifier("profile.save")
                }
            }
            .sheet(isPresented: $editingPhoto) {
                MemberPortraitPicker(owner: owner, previousURL: session.profile?.avatar, name: session.displayName ?? "Profilbild")
            }
            .confirmationDialog("Änderungen verwerfen?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Änderungen verwerfen", role: .destructive) { dismiss() }
                Button("Weiter bearbeiten", role: .cancel) {}
            }
            .alert("Profil konnte nicht gespeichert werden", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(saving || !changes.isEmpty)
    }

    private func field(_ title: LocalizedStringKey, hint: LocalizedStringKey, value: Binding<String>,
                       id: String, lines: ClosedRange<Int> = 1...4) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            TextField(title, text: value, prompt: Text(hint), axis: .vertical)
                .lineLimit(lines).accessibilityIdentifier(id)
        }.padding(.vertical, 4)
    }

    private func save() async {
        let client = JobBridgeSupabaseClient.shared
        let update = changes
        guard !saving, !update.isEmpty else { return }
        guard client.auth.currentSession?.user.id == owner, session.userID == owner else {
            error = "Bitte melde dich erneut an."
            return
        }
        saving = true
        defer { saving = false }
        do {
            let row: Updated = try await client.from("profiles").update(update).eq("id", value: owner)
                .select("id").single().execute().value
            guard row.id == owner, session.userID == owner else { return }
            await session.loadProfile()
            dismiss()
        } catch { self.error = "Deine Eingaben sind noch da. Versuche es erneut." }
    }
}

struct MemberFamilyView: View {
    @EnvironmentObject private var session: JobBridgeSessionStore
    @State private var members: [FamilyMember]?
    @State private var failed = false
    private nonisolated struct FamilyMember: Identifiable, Decodable {
        let profile_id: UUID
        let name: String?
        let relationship: String
        var id: UUID { profile_id }
    }

    var body: some View {
        List {
            Section("Verknüpfte Konten") {
                if failed { Button("Verknüpfungen erneut laden") { Task { await load() } } }
                else if let members {
                    if members.isEmpty { Text("Es sind noch keine Familienkonten verknüpft.").foregroundStyle(.secondary) }
                    ForEach(members) { member in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: member.name ?? "Familienmitglied")
                            Text(member.relationship == "guardian" ? "Erziehungsberechtigte Person" : "Kind").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                } else { ProgressView() }
            }
            Section {
                Link("Familienbereich auf der Website öffnen", destination: URL(string: "https://app.workfa.re/guardian/access")!)
            }
        }
        .navigationTitle("Familie")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        #endif
        .task(id: session.userID) { await load() }
    }

    private func load() async {
        let client = JobBridgeSupabaseClient.shared
        members = nil
        failed = false
        guard let owner = session.userID, owner == client.auth.currentSession?.user.id else { return }
        do {
            let rows: [FamilyMember] = try await client.rpc("my_family_members").execute().value
            guard !Task.isCancelled, owner == session.userID else { return }
            members = rows
        } catch { if !Task.isCancelled, owner == session.userID { failed = true } }
    }
}

struct ProfilePortraitButton<Portrait: View>: View {
    let url: URL?
    let name: String
    @ViewBuilder var portrait: () -> Portrait
    @State private var zoom = false

    var body: some View {
        if let url {
            Button { zoom = true } label: { portrait() }
                .buttonStyle(.plain).accessibilityLabel("Profilbild von " + name + " vergrößern")
                .sheet(isPresented: $zoom) {
                    NavigationStack {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image { image.resizable().scaledToFit().accessibilityLabel(name) }
                            else if phase.error != nil { ContentUnavailableView("Bild nicht verfügbar", systemImage: "photo") }
                            else { ProgressView() }
                        }.padding().navigationTitle(name)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { zoom = false } } }
                    }
                }
        } else { portrait() }
    }
}
