import SwiftUI

struct HomeView: View {
    private enum MemberTab: Hashable {
        case jobs, messages, settings, profile
    }

    let userID: UUID
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var calls = ChatCallCenter.shared
    @State private var selectedTab: MemberTab = .jobs
    @State private var avatar: ProfileAvatarImages?
    @State private var inboxRevision = 0
    @State private var selectedConversation: MemberConversation?
    #if os(iOS)
    @ObservedObject private var notifications = JobBridgeNotifications.shared
    @State private var inboxStackID = UUID()
    @State private var selectedNotice: PushDestination?
    @State private var inaccessiblePush = false
    #endif

    private var profileRole: TabRole? {
        if #available(iOS 27, macOS 27, visionOS 27, *) { return .prominent }
        return nil
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab(value: MemberTab.jobs) {
                NavigationStack {
                    JobsView(userID: userID) { inboxRevision += 1 }
                }
            } label: {
                tabLabel("Jobs finden", for: .jobs, symbol: "briefcase")
            }
            .accessibilityIdentifier("tab.jobs")

            Tab(value: MemberTab.messages) {
                NavigationStack {
                    InboxView(userID: userID, inboxRevision: inboxRevision, selected: $selectedConversation)
                }
                #if os(iOS)
                .id(inboxStackID)
                #endif
            } label: {
                tabLabel("Chats", for: .messages, symbol: "bubble.left")
            }
            .accessibilityIdentifier("tab.messages")

            Tab(value: MemberTab.settings) {
                NavigationStack { MemberSettingsView().jobBridgeFeedHeader("Mehr") { EmptyView() } }
            } label: {
                tabLabel("Mehr", for: .settings, symbol: "ellipsis.circle")
            }
            .accessibilityIdentifier("tab.settings")

            Tab(value: MemberTab.profile, role: profileRole) {
                NavigationStack { MemberProfileView(photo: currentAvatar?.photo).jobBridgeNavigationTitle("Mein Profil") }
            } label: {
                tabLabel("Profil", for: .profile, symbol: "person", photo: currentAvatar?.tabIcon)
            }
            .accessibilityLabel("Mein Profil")
            .accessibilityIdentifier("tab.profile")
        }
        .environmentObject(calls)
        .task(id: scenePhase == .background && calls.call?.status != "active") {
            if scenePhase != .background || calls.call?.status == "active" { await calls.watch(userID) }
        }
        .onChange(of: scenePhase, initial: true) { _,phase in
            calls.foreground = phase != .background
            if phase == .background {
                #if os(iOS)
                calls.enterBackground()
                #endif
                Task {
                    if calls.call?.status == "ringing", calls.call?.kind == nil { await calls.end() }
                    await calls.presence(false)
                }
            }
        }
        .onDisappear { calls.reset() }
        #if os(iOS)
        .task(id: notifications.pending) {
            if let destination = notifications.pending { await open(destination) }
        }
        .onChange(of: selectedTab, initial: true) { _, tab in notifications.inboxVisible(tab == .messages) }
        .sheet(item: $selectedNotice) { destination in
            NavigationStack { NotificationDetailView(owner: userID, id: destination.id) }
        }
        .alert("Mitteilung nicht verfügbar", isPresented: $inaccessiblePush) {
            Button("OK") {}
        } message: { Text("Das Gespräch konnte nicht geöffnet werden.") }
        .safeAreaInset(edge: .top, spacing: 0) {
            if calls.minimized, let call = calls.call {
                Button { calls.minimized = false } label: {
                    Label(call.partner_name, systemImage: "phone.fill").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).frame(minHeight: 44)
                }.buttonStyle(.borderedProminent).tint(JobBridgeTheme.buttonBlue)
                .accessibilityHint("Öffnet den laufenden Anruf.")
            }
        }
        .sheet(isPresented: Binding(get: { calls.meetingURL != nil }, set: { if !$0 { calls.meetingURL = nil } })) {
            if let url = calls.meetingURL {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 18) {
                        Image(systemName: "person.2.fill").font(.largeTitle).foregroundStyle(JobBridgeTheme.buttonBlue)
                        Text("Im Meeting fortfahren").font(.title.bold())
                        Text("Öffne den Raum mit deinem JobBridge-Konto. Über denselben Link kannst du ein weiteres Gerät hinzufügen.")
                            .foregroundStyle(.secondary)
                        Link("Meeting öffnen", destination: url).buttonStyle(.glassProminent)
                        ShareLink(item: url) { Label("Meetinglink teilen", systemImage: "square.and.arrow.up") }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schließen") { calls.meetingURL = nil } } }
                }.presentationDetents([.medium, .large])
            }
        }
        .fullScreenCover(isPresented:Binding(get:{ calls.call != nil && !calls.systemRinging && !calls.minimized },set:{ _ in })) {
            ChatCallPresentation(center:calls)
        }
        #endif
        .alert("JobBridge-Anruf", isPresented: Binding(get: { calls.errorText != nil },set: { if !$0 { calls.errorText=nil } })) {
            Button("OK") {}
        } message: { Text(calls.errorText ?? "") }
        .task(id: session.avatarURL) {
            avatar = nil
            guard let url = session.avatarURL, let loaded = await ProfileAvatarImages.load(url),
                  !Task.isCancelled, session.avatarURL == url else { return }
            avatar = loaded
        }
    }

    #if os(iOS)
    private func open(_ destination: PushDestination) async {
        guard session.userID == userID, destination.recipient == userID, notifications.mayOpen(destination) else {
            notifications.consume(destination)
            return
        }
        defer { notifications.consume(destination) }
        switch destination.target {
        case .notification:
            selectedNotice = destination
        case let .chat(id, direct):
            do {
                let rows = direct
                    ? try await ChatActivityService.directInbox(offset: 0, limit: 1, matching: id)
                    : try await JobBridgeMemberData().conversations(offset: 0, matching: id)
                guard !Task.isCancelled, session.userID == userID, notifications.pending == destination,
                      notifications.mayOpen(destination) else { return }
                guard let chat = rows.first(where: { $0.id == id && $0.isDirect == direct }) else {
                    inaccessiblePush = true
                    return
                }
                selectedNotice = nil
                inboxStackID = UUID()
                selectedConversation = chat
                selectedTab = .messages
                await notifications.markOpened(destination)
            } catch {
                if !Task.isCancelled, session.userID == userID { inaccessiblePush = true }
            }
        }
    }
    #endif

    private var currentAvatar: ProfileAvatarImages? {
        avatar?.url == session.avatarURL ? avatar : nil
    }

    private func tabLabel(_ title: LocalizedStringKey, for tab: MemberTab, symbol: String, photo: Image? = nil) -> some View {
        Label {
            Text(title)
        } icon: {
            if let photo {
                photo.renderingMode(.original)
            } else {
                Image(systemName: symbol)
                    .environment(\.symbolVariants, selectedTab == tab ? .fill : .none)
            }
        }
    }
}

private struct MemberSettingsView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink {
                    WorkfarePayView().jobBridgeNavigationTitle("JobBridge Pay")
                } label: {
                    Label("JobBridge Pay", systemImage: "creditcard")
                }
                .accessibilityIdentifier("settings.pay")
                NavigationLink {
                    MemberFamilyView()
                } label: { Label("Familie", systemImage: "figure.2.and.child.holdinghands") }
                .accessibilityIdentifier("more.family")
            }
            #if os(iOS)
            Section {
                NavigationLink {
                    PushSettingsView()
                } label: { Label("Mitteilungen", systemImage: "bell") }
            }
            #endif
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Punkte sammeln")
                        Text("Das Punkteprogramm ist in Vorbereitung.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "star.circle") }
            }
            Section {
                Link(destination: JobBridgeWeb.passwordRecovery) {
                    Label("Passwort zurücksetzen", systemImage: "key")
                }
                Link(destination: JobBridgeWeb.help) { Label("Hilfe und Kontakt", systemImage: "questionmark.bubble") }
                Link(destination: JobBridgeWeb.privacy) { Label("Datenschutz", systemImage: "hand.raised") }
            }
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
               let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                Section("Über JobBridge") {
                    if let license = Bundle.main.url(forResource:"SupabaseLicense",withExtension:"txt") {
                        NavigationLink("Open-Source-Lizenzen") {
                            ScrollView { Text((try? String(contentsOf:license,encoding:.utf8)) ?? "")
                                .font(.body).textSelection(.enabled).padding() }.navigationTitle("Supabase Swift")
                        }
                    }
                    LabeledContent("Version") { Text(verbatim: "\(version) (\(build))") }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(JobBridgeTheme.canvas)
    }
}
