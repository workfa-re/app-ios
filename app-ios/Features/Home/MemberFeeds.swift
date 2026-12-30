import SwiftUI

struct JobsView: View {
    let userID: UUID
    let revision: Int
    let navigate: (MemberDestination) -> Void
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var creatingOffer = false
    @State private var offerRevision = 0
    @State private var discovery = JobDiscovery()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searching = false
    @State private var editingFilters = false
    @FocusState private var focused: Bool

    private var title: String { session.profile?.isProvider == true ? "Meine Jobs" : "Jobs finden" }

    var body: some View {
        Group {
            if let profile = session.profile {
                JobResults(userID: userID, profile: profile, revision: revision + offerRevision,
                           discovery: discovery, searching: searching, navigate: navigate,
                           editFilters: { focused = false; editingFilters = true }, reset: reset)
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
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .navigationTitle(title)
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && creatingOffer {
                creatingOffer = false
                offerRevision += 1
            }
        }
        .sheet(isPresented: $editingFilters) {
            JobFilterSheet(filters: discovery.filters) { discovery.filters = $0 }
        }
    }

    private var transitionAnimation: Animation? {
        reduceMotion ? nil : .smooth(duration: 0.38, extraBounce: 0.03)
    }

    private func reset() {
        focused = false
        withAnimation(transitionAnimation) {
            searching = false
            discovery = JobDiscovery()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Jobtitel suchen", text: $discovery.text)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .onChange(of: discovery.text) { _, text in
                            if text.count > 72 { discovery.text = String(text.prefix(72)) }
                        }
                        .task {
                            if !reduceMotion {
                                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                            }
                            if searching { focused = true }
                        }
                        .onSubmit { focused = false }
                        .accessibilityIdentifier("jobs.query")
                    if !discovery.text.isEmpty {
                        Button { discovery.text = ""; focused = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                        }.accessibilityLabel("Suchtext löschen")
                    }
                }
                .padding(.leading, 14)
                .frame(minHeight: 46)
                .background(JobBridgeTheme.fieldSurface, in: .capsule)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                Button {
                    focused = false
                    withAnimation(transitionAnimation) {
                        searching = false
                        discovery.text = ""
                    }
                } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                }.accessibilityLabel("Suche schließen")
            } else {
                JobBridgeBrandHeading(title: title, isFeed: true)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Spacer(minLength: 0)
                if session.profile != nil {
                    Button { withAnimation(transitionAnimation) { searching = true } } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 19, weight: .medium))
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .accessibilityLabel("Jobs durchsuchen")
                    .accessibilityIdentifier("jobs.search")
                }
                if session.profile?.isProvider == true {
                    Button {
                        creatingOffer = true
                        openURL(JobBridgeWeb.createOffer)
                    } label: {
                        Image(systemName: "plus").font(.system(size: 19, weight: .medium))
                            .frame(width: 44, height: 44)
                            .foregroundStyle(.white)
                            .glassEffect(.regular.tint(JobBridgeTheme.buttonBlue).interactive(), in: .circle)
                    }
                    .accessibilityLabel("Job anbieten")
                    .accessibilityHint("Öffnet die Angebotserstellung auf der JobBridge-Website.")
                    .accessibilityIdentifier("jobs.create")
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: 652)
        .frame(maxWidth: .infinity)
        .background(JobBridgeTheme.canvas.ignoresSafeArea(edges: .top))
    }
}

private struct JobResults: View {
    let userID: UUID
    let profile: MemberProfile
    let revision: Int
    let discovery: JobDiscovery
    let searching: Bool
    let navigate: (MemberDestination) -> Void
    let editFilters: () -> Void
    let reset: () -> Void
    @EnvironmentObject private var pay: PayOverviewStore

    private struct FeedKey: Equatable {
        let profile: MemberProfile
        let revision: Int
        let discovery: JobDiscovery
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var items: [MemberJob] = []
    @State private var offset = 0
    @State private var more = false
    @State private var loading = true
    @State private var failed = false
    @State private var retryFromStart = false
    @State private var activeRequest: UUID?
    @State private var loadedKey: FeedKey?
    @State private var firstPageID = UUID()

    private var feedKey: FeedKey { FeedKey(profile: profile, revision: revision, discovery: discovery) }

    private var browsing: Bool { !searching && !discovery.isFiltered }
    private var heading: String {
        if discovery.isFiltered { return "Ergebnisse" }
        return profile.isProvider ? "Deine Angebote" : "Aktuelle Jobs"
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: 0).id("feed.top")
                    if browsing {
                        JobPayEntry { navigate(.pay) }
                            .padding(.top, 6).padding(.bottom, 17)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    filterHeader.padding(.bottom, 8)
                    results
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: 652)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: searching) { _, _ in
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.38)) {
                    reader.scrollTo("feed.top", anchor: .top)
                }
            }
            .onChange(of: discovery) { _, _ in
                reader.scrollTo("feed.top", anchor: .top)
            }
        }
        .refreshable {
            async let earnings: Void = pay.refresh()
            await fetch(replace: true)
            await earnings
        }
        .task(id: feedKey) {
            guard loadedKey != feedKey else { return }
            if loadedKey?.discovery != discovery || loadedKey?.profile != profile {
                activeRequest = nil
                items = []
                loadedKey = nil
                loading = true
                more = false
                failed = false
                offset = 0
            }
            if items.isEmpty && discovery.hasSearch {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            await fetch(replace: true)
        }
    }

    @ViewBuilder private var results: some View {
        if items.isEmpty {
            status.frame(maxWidth: .infinity, minHeight: 140)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(items) { job in
                    JobCardView(job: job, profile: profile,
                                openJob: { navigate(.job(job)) },
                                openProvider: { navigate(.provider($0)) })
                }
                if failed {
                    retry
                } else if more {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                        .accessibilityLabel("Weitere Jobs laden")
                        .id(firstPageID)
                        .task(id: offset) { await fetch(replace: false) }
                }
            }
            .padding(.bottom, 12)
        }
    }

    private var filterHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 12) {
                Text(heading)
                    .font(JobFeedType.font(size: 22, relativeTo: .title2, weight: .semibold))
                    .tracking(-0.55).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: editFilters) {
                    Label("Filter", systemImage: "slider.horizontal.3")
                        .font(JobFeedType.font(size: 15, relativeTo: .subheadline, weight: .medium))
                        .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(JobBridgeTheme.accent)
                .accessibilityIdentifier("jobs.filters")
            }
            if discovery.filters != JobFilters() {
                HStack(spacing: 6) {
                    if let category = discovery.filters.category {
                        JobCategoryArt(category: category, size: 28)
                    }
                    Text(discovery.filters.labels.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button(action: reset) {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Suche und Filter zurücksetzen")
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 2)
    }

    @ViewBuilder private var status: some View {
        if loading {
            ProgressView().accessibilityLabel("Jobs laden")
        } else if failed {
            ContentUnavailableView {
                Label("Laden fehlgeschlagen", systemImage: "wifi.exclamationmark")
            } actions: { retry }
        } else if discovery.isFiltered {
            ContentUnavailableView {
                Label("Keine passenden Jobs", systemImage: "magnifyingglass")
            } actions: { Button("Suche und Filter zurücksetzen", action: reset) }
        } else if profile.isProvider {
            ContentUnavailableView("Noch keine Jobangebote", systemImage: "briefcase",
                                   description: Text("Über das Plus kannst du deinen ersten Job anbieten."))
        } else {
            ContentUnavailableView("Gerade keine offenen Jobs", systemImage: "briefcase",
                                   description: Text("Neue Angebote für deine Region erscheinen hier."))
        }
    }

    private var retry: some View {
        Button("Erneut versuchen") { Task { await fetch(replace: retryFromStart) } }
            .disabled(loading).frame(maxWidth: .infinity, minHeight: 44)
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
            let page = try await JobBridgeMemberData().jobs(for: userID, profile: profile, offset: start,
                                                            discovery: discovery)
            guard !Task.isCancelled, activeRequest == ticket else { return }
            if replace {
                loadedKey = feedKey
                firstPageID = UUID()
                items = []
            }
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
