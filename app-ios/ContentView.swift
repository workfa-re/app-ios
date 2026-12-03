import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = JobBridgeSessionStore()

    @State private var pendingCallLink: UUID?

    var body: some View {
        Group {
            if let userID = session.userID {
                HomeView(userID: userID)
                    .id(userID)
            } else {
                EntryFlowView()
            }
        }
        .environmentObject(session)
        .task { await session.observeAuth() }
        #if os(iOS)
        .onOpenURL { url in
            guard url.scheme == "jobbridge", url.host == "meeting", url.pathComponents.count == 2,
                  let id = UUID(uuidString: url.lastPathComponent) else { return }
            pendingCallLink = id
        }
        .task(id: [pendingCallLink, session.userID]) {
            guard let meeting = pendingCallLink, session.userID != nil else { return }
            await ChatCallCenter.shared.openMeeting(meeting)
            if !Task.isCancelled, pendingCallLink == meeting { pendingCallLink = nil }
        }
        .task(id: "\(session.userID?.uuidString ?? "")/\(scenePhase == .active)") {
            if scenePhase == .active || session.userID == nil { await JobBridgeNotifications.shared.configure(for: session.userID) }
        }
        #endif
        .task(id: session.userID) {
            #if os(iOS)
            JobBridgeVoIP.current?.configure(for: session.userID)
            #endif
            await session.loadProfile()
        }
    }
}
