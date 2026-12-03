import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = JobBridgeSessionStore()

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
