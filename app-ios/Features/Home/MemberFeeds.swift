import SwiftUI

struct JobsView: View {
    let userID: UUID
    var applicationChanged: () -> Void = {}
    @EnvironmentObject private var session: JobBridgeSessionStore
    private let data = JobBridgeMemberData()
    private enum Destination: Hashable {
        case job(MemberJob)
        case provider(JobCreator)
        case pay
    }

    @State private var destination: Destination?
    @State private var revision = 0
    private let gutter: CGFloat = 16

    private var title: String {
        session.profile?.isProvider == true ? "Deine Angebote" : "Jobs finden"
    }

    private struct FeedKey: Equatable {
        let profile: MemberProfile
        let revision: Int
    }

    var body: some View {
        Group {
            if let profile = session.profile {
                MemberFeed(key: FeedKey(profile: profile, revision: revision), load: { offset in
                    try await data.jobs(for: userID, profile: profile, offset: offset)
                }) { job in
                    JobCardView(job: job, profile: profile,
                                openJob: { destination = .job(job) },
                                openProvider: { destination = .provider($0) })
                    .listRowInsets(EdgeInsets(top: 0, leading: gutter, bottom: 14, trailing: gutter))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } empty: {
                    if profile.isProvider {
                        ContentUnavailableView("Noch keine Jobangebote", systemImage: "briefcase",
                                               description: Text("Hier findest du deine veröffentlichten Angebote."))
                    } else {
                        ContentUnavailableView("Gerade keine offenen Jobs", systemImage: "briefcase",
                                               description: Text("Neue Angebote für deine Region erscheinen hier."))
                    }
                } header: { hasJobs in
                    VStack(alignment: .leading, spacing: 0) {
                        if profile.accountType == "job_seeker" {
                            JobPayEntry(owner: userID) { destination = .pay }.id(userID)
                            if hasJobs {
                                Text("Jobangebote")
                                    .font(JobFeedType.font(size: 21, relativeTo: .title3, weight: .semibold))
                                    .accessibilityAddTraits(.isHeader)
                                    .padding(.top, 4)
                                    .padding(.bottom, 12)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets(top: 0, leading: gutter, bottom: 0, trailing: gutter))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .contentMargins(.top, 0, for: .scrollContent)
            } else if session.profileUnavailable {
                ContentUnavailableView {
                    Label("Jobs konnten nicht geladen werden", systemImage: "wifi.exclamationmark")
                } actions: {
                    Button("Erneut versuchen") { Task { await session.loadProfile() } }
                }
            } else {
                ProgressView("Jobs laden")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(JobBridgeTheme.canvas)
        .jobBridgeFeedHeader(title) { EmptyView() }
        .navigationDestination(item: $destination) { target in
            switch target {
            case let .job(job):
                if let profile = session.profile {
                    JobDetailView(job: job, profile: profile) { _ in
                        revision += 1
                        applicationChanged()
                    }
                }
            case let .provider(creator):
                JobProviderProfileView(creator: creator)
            case .pay:
                WorkfarePayView().jobBridgeNavigationTitle("JobBridge Pay")
            }
        }
    }
}

private struct MemberFeed<Row: Identifiable, Key: Equatable, RowView: View, Empty: View, Header: View>: View {
    let key: Key
    let load: (Int) async throws -> [Row]
    var refreshVisible = false
    @Environment(\.scenePhase) private var scenePhase
    let row: (Row) -> RowView
    let empty: () -> Empty
    let header: (Bool) -> Header

    init(key: Key, load: @escaping (Int) async throws -> [Row], refreshVisible: Bool = false,
         @ViewBuilder row: @escaping (Row) -> RowView,
         @ViewBuilder empty: @escaping () -> Empty,
         @ViewBuilder header: @escaping (Bool) -> Header = { _ in EmptyView() }) {
        self.key = key
        self.load = load
        self.refreshVisible = refreshVisible
        self.row = row
        self.empty = empty
        self.header = header
    }

    @State private var items: [Row] = []
    @State private var offset = 0
    @State private var more = false
    @State private var loading = true
    @State private var failed = false
    @State private var retryFromStart = false
    @State private var activeRequest: UUID?

    var body: some View {
        List {
            header(!items.isEmpty)
            if Header.self != EmptyView.self, items.isEmpty {
                status
                    .frame(maxWidth: .infinity, minHeight: 160)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(items, content: row)
            if !items.isEmpty && (more || failed) {
                Button(failed ? "Erneut versuchen" : "Weitere laden") {
                    Task { await fetch(replace: failed && retryFromStart) }
                }
                .disabled(loading)
            }
        }
        .overlay {
            if Header.self == EmptyView.self, items.isEmpty { status }
        }
        .scrollContentBackground(.hidden)
        .background(JobBridgeTheme.canvas)
        .refreshable { await fetch(replace: true) }
        .task(id: refreshVisible && scenePhase == .active) {
            guard refreshVisible, scenePhase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                if !loading && (offset <= JobBridgeMemberData.pageSize) {
                    await fetch(replace: true)
                }
            }
        }
        .task(id: key) {
            items = []
            offset = 0
            more = false
            await fetch(replace: true)
        }
    }

    @ViewBuilder private var status: some View {
        if loading {
            ProgressView().accessibilityLabel("Wird geladen")
        } else if failed {
            ContentUnavailableView {
                Label("Laden fehlgeschlagen", systemImage: "wifi.exclamationmark")
            } actions: {
                Button("Erneut versuchen") { Task { await fetch(replace: true) } }
            }
        } else {
            empty()
        }
    }

    private func fetch(replace: Bool) async {
        if !replace && (loading || !more) { return }
        let ticket = UUID()
        activeRequest = ticket
        loading = true
        failed = false
        defer { if activeRequest == ticket { loading = false } }
        let start = replace ? 0 : offset
        do {
            let page = try await load(start)
            guard !Task.isCancelled, activeRequest == ticket else { return }
            if replace { items = [] }
            var known = Set(items.map(\.id))
            items.append(contentsOf: page.filter { known.insert($0.id).inserted })
            offset = start + page.count
            more = page.count == JobBridgeMemberData.pageSize
        } catch {
            if !Task.isCancelled, activeRequest == ticket {
                retryFromStart = replace
                failed = true
            }
        }
    }
}
