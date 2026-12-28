import SwiftUI

extension JobBridgeSessionStore {
    var payIdentity: PayIdentity? {
        guard let owner = userID, let profile else { return nil }
        return PayIdentity(owner: owner, role: profile.accountType ?? "")
    }
}

enum MemberDestination: Hashable {
    case job(MemberJob)
    case provider(JobCreator)
    case pay
    case payment(UUID)
    case chat(MemberConversation)
    case archive
}

struct HomeView: View {
    private enum MemberTab: Hashable {
        case jobs, messages, settings, profile
    }

    let userID: UUID
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var calls = ChatCallCenter.shared
    @StateObject private var pay = PayOverviewStore(fetch: JobBridgePayData.overview)
    @State private var selectedTab: MemberTab = .jobs
    @State private var avatar: ProfileAvatarImages?
    @State private var inboxRevision = 0
    @State private var jobRevision = 0
    @State private var navigationPath: [MemberDestination] = []
    #if os(iOS)
    @ObservedObject private var notifications = JobBridgeNotifications.shared
    @State private var selectedNotice: PushDestination?
    @State private var inaccessiblePush = false
    #endif

    private var profileRole: TabRole? {
        if #available(iOS 27, macOS 27, visionOS 27, *) { return .prominent }
        return nil
    }

    private var navigation: some View {
        NavigationStack(path: $navigationPath) {
            tabs.navigationDestination(for: MemberDestination.self, destination: destination)
        }
    }

    private func push(_ target: MemberDestination) { navigationPath.append(target) }

    @ViewBuilder private func destination(_ target: MemberDestination) -> some View {
        switch target {
        case let .job(job):
            if let profile = session.profile {
                JobDetailView(job: job, profile: profile) { _ in
                    jobRevision += 1
                    inboxRevision += 1
                }
            }
        case let .provider(creator): JobProviderProfileView(creator: creator)
        case .pay: JobBridgePayView()
        case .payment(let id): PayPaymentDetail(paymentID: id) { push(.chat($0)) }
        case let .chat(chat):
            ConversationView(conversation: chat, userID: userID) { inboxRevision += 1 }
                .id(chat.id)
        case .archive:
            InboxView(userID: userID, inboxRevision: inboxRevision, archived: true, navigate: push)
        }
    }

    var body: some View {
        navigation
        .environmentObject(calls)
        .environmentObject(pay)
        .task(id: session.payIdentity) { await pay.bind(session.payIdentity) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, session.payIdentity != nil {
                Task { await pay.refresh() }
            }
        }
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
                    HStack(spacing: 9) {
                        Image(systemName: "phone.fill").imageScale(.small)
                        Text(verbatim: call.partner_name).fontWeight(.semibold).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .background(JobBridgeTheme.buttonBlue.ignoresSafeArea(edges: .top))
                .accessibilityLabel("Zurück zum Anruf mit " + call.partner_name)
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
                selectedTab = .messages
                navigationPath = [.chat(chat)]
                await notifications.markOpened(destination)
            } catch {
                if !Task.isCancelled, session.userID == userID { inaccessiblePush = true }
            }
        }
    }
    #endif

    // Pushing a detail moves the whole tab container, keeping the bar attached to the
    // homepage for the full interactive back gesture, including a cancelled swipe.
    private var tabs: some View {
        TabView(selection: $selectedTab) {
            Tab(value: MemberTab.jobs) {
                JobsView(userID: userID, revision: jobRevision, navigate: push)
            } label: { tabLabel(session.profile?.isProvider == true ? "Meine Jobs" : "Jobs finden", for: .jobs, symbol: "square.grid.2x2") }
            .accessibilityIdentifier("tab.jobs")

            Tab(value: MemberTab.messages) {
                InboxView(userID: userID, inboxRevision: inboxRevision, navigate: push)
            } label: { tabLabel("Chats", for: .messages, symbol: "bubble.left.and.bubble.right") }
            .accessibilityIdentifier("tab.messages")

            Tab(value: MemberTab.settings) {
                MemberSettingsView().jobBridgeFeedHeader("Mehr") { EmptyView() }
            } label: { tabLabel("Mehr", for: .settings, symbol: "ellipsis") }
            .accessibilityIdentifier("tab.settings")

            Tab(value: MemberTab.profile, role: profileRole) {
                MemberProfileView(photo: currentAvatar?.photo)
                    .jobBridgeFeedHeader("Mein Profil") { EmptyView() }
            } label: { tabLabel("Profil", for: .profile, symbol: "person.crop.circle", photo: currentAvatar?.tabIcon) }
            .accessibilityLabel("Mein Profil")
            .accessibilityIdentifier("tab.profile")
        }
    }

    private var currentAvatar: ProfileAvatarImages? {
        avatar?.url == session.avatarURL ? avatar : nil
    }

    private func tabLabel(_ title: LocalizedStringKey, for tab: MemberTab, symbol: String, photo: Image? = nil) -> some View {
        Group {
            if let photo {
                photo.renderingMode(.original)
            } else {
                Image(systemName: symbol)
                    .environment(\.symbolVariants, selectedTab == tab ? .fill : .none)
            }
        }
        .accessibilityLabel(Text(title))
        .help(Text(title))
    }
}

private struct MemberSettingsView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink(value: MemberDestination.pay) {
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
                    NavigationLink("Open-Source-Lizenzen") {
                        List {
                            license("Supabase Swift", resource: "SupabaseLicense")
                            license("LiveKit und WebRTC", resource: "CallSDKLicenses")
                        }
                        .navigationTitle("Open-Source-Lizenzen")
                    }
                    LabeledContent("Version") { Text(verbatim: "\(version) (\(build))") }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(JobBridgeTheme.canvas)
    }

    @ViewBuilder private func license(_ title: String, resource: String) -> some View {
        if let file = Bundle.main.url(forResource: resource, withExtension: "txt") {
            NavigationLink(title) {
                ScrollView {
                    Text((try? String(contentsOf: file, encoding: .utf8)) ?? "")
                        .font(.body).textSelection(.enabled).padding()
                }
                .navigationTitle(title)
            }
        }
    }

}
