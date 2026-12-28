import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = JobBridgeSessionStore()

    @State private var pendingCallLink: UUID?

    var body: some View {
        ZStack {
            if let mountedID = session.mountedUserID {
                HomeView(userID: mountedID)
                    .id(mountedID)
                    .opacity(session.userID == mountedID ? 1 : 0)
                    .allowsHitTesting(session.userID == mountedID)
                    .accessibilityHidden(session.userID != mountedID)
            }
            switch session.route.state {
            case .member: EmptyView()
            case .entry: EntryFlowView()
            case .reauthenticate: EntryFlowView(requiresLogin: true)
            case .checking, .renewing, .retry:
                SessionStatusView(needsRetry: session.route.state == .retry, retry: session.checkOnReturn)
            }
        }
        .environmentObject(session)
        .task { await session.observeAuth() }
        .task(id: session.route.refresh) {
            if let request = session.route.refresh { await session.restore(request) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.checkOnReturn() }
        }
        #if os(iOS)
        .onOpenURL { url in
            guard let id = JobBridgeWeb.meetingID(in: url) else { return }
            pendingCallLink = id
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            guard let url = activity.webpageURL, let id = JobBridgeWeb.meetingID(in: url) else { return }
            pendingCallLink = id
        }
        .task(id: [pendingCallLink, session.userID]) {
            guard let meeting = pendingCallLink, session.userID != nil else { return }
            await ChatCallCenter.shared.openMeeting(meeting)
            if !Task.isCancelled, pendingCallLink == meeting { pendingCallLink = nil }
        }
        .task(id: "\(session.userID?.uuidString ?? "")/\(scenePhase == .active)/\(session.route.state == .entry || session.route.state == .reauthenticate)") {
            guard session.userID != nil || session.route.state == .entry || session.route.state == .reauthenticate else { return }
            JobBridgeVoIP.current?.refreshRegistration()
            if scenePhase == .active || session.userID == nil { await JobBridgeNotifications.shared.configure(for: session.userID) }
        }
        #endif
        .task(id: session.userID) {
            await session.loadProfile()
        }
    }
}
