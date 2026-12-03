import SwiftUI
import Supabase

struct MemberProfileView: View {
    let photo: CGImage?
    @EnvironmentObject private var session: JobBridgeSessionStore
    @State private var editing = false
    @State private var signOutError = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    ProfilePortraitButton(url: session.avatarURL, name: session.displayName ?? "Profil") {
                        Group {
                            if let photo {
                                Image(decorative: photo, scale: 1).resizable().scaledToFill()
                            } else {
                                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                            }
                        }.frame(width: 66, height: 66).clipShape(.circle)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: session.displayName ?? "Mein Profil").font(.title2.bold())
                        if let city = session.profile?.city, !city.isEmpty { Text(verbatim: city).foregroundStyle(.secondary) }
                    }
                }
                if let profile = session.profile, let owner = session.userID {
                    MemberPortraitPicker(owner: owner, previousURL: profile.avatar)
                    Button("Profil bearbeiten", systemImage: "pencil") { editing = true }
                } else if session.profileUnavailable {
                    Button("Profil erneut laden") { Task { await session.loadProfile() } }
                }
            }
            if let profile = session.profile {
                if let bio = profile.bio, !bio.isEmpty { Section("Über mich") { Text(verbatim: bio).textSelection(.enabled) } }
                if profile.isProvider, let id = session.userID { Section { JobProviderOffersSection(providerID: id) } }
                if !profile.isProvider {
                    ProfileTextSection(title: "Fähigkeiten", text: profile.skills)
                    ProfileTextSection(title: "Interessen", text: profile.interests)
                }
                if let available = profile.availability, !available.isEmpty { Section("Verfügbarkeit") { Text(verbatim: available) } }
                Section { ProfileReviewsDisclosure() }
            }
            Section("Privates Konto") {
                if let email = session.email { LabeledContent("E-Mail-Adresse", value: email).textSelection(.enabled) }
                NavigationLink { MemberFamilyView() } label: { Label("Familie", systemImage: "person.2") }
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

private struct ProfileTextSection: View {
    let title: String
    let text: String?
    var body: some View {
        if let text, !text.isEmpty { Section(title) { Text(verbatim: text).textSelection(.enabled) } }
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
        if !profile.isProvider {
            field("skills", skills, profile.skills)
            field("interests", interests, profile.interests)
        }
        return changed
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Über mich") { TextField("", text: $bio, axis: .vertical).lineLimit(3...8).accessibilityLabel("Über mich") }
                if !profile.isProvider {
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
        guard let owner = session.userID, owner == client.auth.currentSession?.user.id else { return }
        failed = false
        do {
            let rows: [FamilyMember] = try await client.rpc("my_family_members").execute().value
            guard !Task.isCancelled, owner == session.userID else { return }
            members = rows
        } catch { if !Task.isCancelled, owner == session.userID { failed = true } }
    }
}

struct ProfileReviewsDisclosure: View {
    var body: some View {
        DisclosureGroup("Bewertungen") {
            Text("Bewertungen sind noch nicht verfügbar.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        }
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
