import SwiftUI
import Supabase

struct MemberProfileView: View {
    let photo: CGImage?
    @EnvironmentObject private var session: JobBridgeSessionStore
    @State private var editing = false
    @State private var signOutError = false

    var body: some View {
        List {
            if let profile = session.profile, let owner = session.userID {
                let identity = PublicMemberIdentity(id: owner, profile: profile, imageURL: session.avatarURL)
                Section {
                    VStack(alignment: .leading, spacing: 18) {
                        ProfileIdentityHeading(name: identity.name, role: identity.role, city: identity.city) {
                            MemberProfilePortrait(identity: identity, photo: photo)
                        }
                        HStack(spacing: 10) {
                            Button("Bearbeiten", systemImage: "pencil") { editing = true }
                                .buttonStyle(.borderedProminent).tint(JobBridgeTheme.buttonBlue)
                            NavigationLink {
                                MemberPublicPreview(identity: identity, photo: photo)
                            } label: { Label("Vorschau", systemImage: "eye") }
                                .buttonStyle(.bordered).accessibilityLabel("Öffentliche Profilvorschau")
                        }.font(.subheadline.weight(.semibold))
                    }.padding(.vertical, 8)
                }.listRowBackground(Color.clear)
                if let bio = identity.bio { Section(identity.aboutTitle) { Text(verbatim: bio).textSelection(.enabled) } }
                else { Section(identity.aboutTitle) { Button("Beschreibung hinzufügen") { editing = true } } }
                if profile.isProvider { Section { JobProviderOffersSection(providerID: owner) } }
                ProfileTextSection(title: "Fähigkeiten", text: identity.skills)
                ProfileTextSection(title: "Interessen", text: identity.interests)
                Section("Nur für dich") {
                    let street = [profile.street, profile.houseNumber].compactMap { $0?.nonEmpty }.joined(separator: " ")
                    let city = [profile.zip, profile.city].compactMap { $0?.nonEmpty }.joined(separator: " ")
                    if !street.isEmpty || !city.isEmpty {
                        LabeledContent("Anschrift", value: [street, city].filter { !$0.isEmpty }.joined(separator: "\n"))
                    }
                    if let available = profile.availability?.nonEmpty { LabeledContent("Verfügbarkeit", value: available) }
                    if let email = session.email { LabeledContent("E-Mail", value: email).textSelection(.enabled) }
                    NavigationLink { MemberFamilyView() } label: { Label("Familie", systemImage: "person.2") }
                }
            } else if session.profileUnavailable {
                Button("Profil erneut laden") { Task { await session.loadProfile() } }
            } else { ProgressView().accessibilityLabel("Profil wird geladen") }
            Section {
                Button(role: .destructive) {
                    Task { do { try await session.signOut() } catch { signOutError = true } }
                } label: { Text(session.isSigningOut ? "Abmeldung läuft" : "Ausloggen") }
                    .disabled(session.isSigningOut).accessibilityIdentifier("account.logout")
            }
        }
        .sheet(isPresented: $editing) {
            if let profile = session.profile, let owner = session.userID { MemberProfileEditor(profile: profile, owner: owner) }
        }
        .scrollContentBackground(.hidden).background(JobBridgeTheme.canvas)
        .alert("Abmeldung fehlgeschlagen", isPresented: $signOutError) { Button("OK") {} }
        message: { Text("Versuche es gleich noch einmal.") }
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
    @ViewBuilder let portrait: () -> Portrait

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 18) { portrait(); labels.fixedSize(horizontal: true, vertical: false) }
            VStack(alignment: .leading, spacing: 12) { portrait(); labels }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            let subtitle = [role, city].compactMap { $0?.nonEmpty }.joined(separator: " · ")
            if !subtitle.isEmpty { Text(verbatim: subtitle).font(.subheadline).foregroundStyle(.secondary) }
            Label("Noch keine öffentlichen Bewertungen", systemImage: "star")
                .font(.footnote).foregroundStyle(.secondary).padding(.top, 3)
        }.fixedSize(horizontal: false, vertical: true)
    }
}

private struct MemberProfilePortrait: View {
    let identity: PublicMemberIdentity
    let photo: CGImage?
    var body: some View {
        ProfilePortraitButton(url: identity.photoURL, name: identity.name) {
            ZStack {
                Circle().fill(JobBridgeTheme.fieldSurface)
                if let photo { Image(decorative: photo, scale: 1).resizable().scaledToFill() }
                else {
                    Text(verbatim: identity.name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                        .font(.title.weight(.semibold)).foregroundStyle(JobBridgeTheme.accent)
                }
            }.frame(width: 92, height: 92).clipShape(.circle)
        }
    }
}

private struct MemberPublicPreview: View {
    let identity: PublicMemberIdentity
    let photo: CGImage?
    var body: some View {
        List {
            Section {
                ProfileIdentityHeading(name: identity.name, role: identity.role, city: identity.city) {
                    MemberProfilePortrait(identity: identity, photo: photo)
                }
                if identity.verified { Label("Adresse geprüft", systemImage: "checkmark.shield") }
            }.listRowBackground(Color.clear)
            if let bio = identity.bio { Section(identity.aboutTitle) { Text(verbatim: bio).textSelection(.enabled) } }
            if identity.isProvider { Section { JobProviderOffersSection(providerID: identity.id) } }
            ProfileTextSection(title: "Fähigkeiten", text: identity.skills)
            ProfileTextSection(title: "Interessen", text: identity.interests)
            if let joined = identity.joined {
                LabeledContent("Mitglied seit") { Text(joined, format: .dateTime.month(.wide).year().locale(Locale(identifier: "de_DE"))) }
            }
        }
        .scrollContentBackground(.hidden).background(JobBridgeTheme.canvas)
        .navigationTitle("Öffentliche Vorschau")
    }
}

private struct ProfileTextSection: View {
    let title: String
    let text: String?
    var body: some View {
        if let text = text?.nonEmpty {
            Section(title) { ProfileTagLine(text: text) }
        }
    }
}

struct ProfileTagLine: View {
    let text: String
    var body: some View {
        let values = text.split(separator: ",").compactMap { String($0).nonEmpty }
        Text(verbatim: values.joined(separator: "  ·  ")).textSelection(.enabled)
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
            if value != (old ?? "") { changed[key] = value.isEmpty ? .null : .string(value) }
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
                    MemberPortraitPicker(owner: owner, previousURL: session.profile?.avatar)
                } header: { Text("Profilbild") } footer: { Text("Fotoänderungen werden sofort gespeichert.") }
                Section(profile.providerKind == "company" && profile.isProvider ? "Über das Unternehmen" : "Über mich") { TextField("", text: $bio, axis: .vertical).lineLimit(3...8).accessibilityLabel("Über mich") }
                if profile.accountType == "job_seeker" {
                    Section("Fähigkeiten") { TextField("", text: $skills, axis: .vertical).accessibilityLabel("Fähigkeiten") }
                    Section { TextField("", text: $interests, axis: .vertical).accessibilityLabel("Interessen") }
                        header: { Text("Interessen") } footer: { Text("Mehrere Angaben mit Komma trennen.") }
                }
                Section("Verfügbarkeit") { TextField("", text: $availability, axis: .vertical).accessibilityLabel("Verfügbarkeit") }
                if let error { Text(verbatim: error).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("Profil bearbeiten")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) { Button("Speichern") { Task { await save() } }.disabled(saving || changes.isEmpty) }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save() async {
        let client = JobBridgeSupabaseClient.shared
        guard !saving, client.auth.currentSession?.user.id == owner, session.userID == owner else { return }
        saving = true
        defer { saving = false }
        do {
            let row: Updated = try await client.from("profiles").update(changes).eq("id", value: owner)
                .select("id").single().execute().value
            guard row.id == owner, session.userID == owner else { return }
            await session.loadProfile()
            dismiss()
        } catch { self.error = "Dein Profil konnte nicht gespeichert werden. Versuche es erneut." }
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
        }.navigationTitle("Familie").task(id: session.userID) { await load() }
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
