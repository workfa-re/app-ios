#if os(iOS)
import PushKit
import Supabase
import UIKit

@MainActor
final class JobBridgeVoIP: NSObject, UIApplicationDelegate, PKPushRegistryDelegate {
    static let installationID: UUID = {
        let defaults = UserDefaults.standard
        let key = "jobbridge.voice.installation"
        if let stored = defaults.string(forKey: key), let id = UUID(uuidString: stored) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: key)
        return id
    }()

    static private(set) weak var current: JobBridgeVoIP?
    private var registry: PKPushRegistry?
    private var owner: UUID?
    private var registeredToken: String?
    private var deviceToken: String?
    private var registration: Task<Void, Never>?
    private let client = JobBridgeSupabaseClient.shared

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Self.current = self
        JobBridgeNotifications.shared.launch()
        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        self.registry = registry
        configure(for: client.auth.currentSession?.user.id)
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        JobBridgeNotifications.shared.receivedToken(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        JobBridgeNotifications.shared.registrationFailed()
    }

    func configure(for user: UUID?) {
        if owner != user {
            registration?.cancel()
            registeredToken = nil
            owner = user
        }
        registry?.desiredPushTypes = user == nil ? [] : [.voIP]
        if let token = registry?.pushToken(for: .voIP) { deviceToken = Self.hex(token) }
        registerToken()
    }

    func removeRegistration() async {
        registration?.cancel()
        owner = nil
        registeredToken = nil
        registry?.desiredPushTypes = []
        _ = try? await client.rpc("chat_voip_unregister", params: ["p_device": Self.installationID]).execute()
    }

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        deviceToken = Self.hex(pushCredentials.token)
        registerToken()
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        registration?.cancel()
        deviceToken = nil
        registeredToken = nil
        if owner != nil {
            registration = Task { _ = try? await client.rpc("chat_voip_unregister", params: ["p_device": Self.installationID]).execute() }
        }
    }

    func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType, completion: @escaping () -> Void) {
        guard type == .voIP else { completion(); return }
        let data = payload.dictionaryPayload
        let id = (data["call"] as? String).flatMap(UUID.init(uuidString:))
        let recipient = (data["recipient"] as? String).flatMap(UUID.init(uuidString:))
        let forSession = recipient != nil && recipient == client.auth.currentSession?.user.id && id != nil
        let reportedID = id ?? UUID()
        let name = forSession ? (data["name"] as? String ?? "JobBridge") : "JobBridge"
        if forSession { ChatCallCenter.shared.useSystemRinger(for: reportedID) }
        JobBridgeCallKit.shared.reportNewIncomingCall(id: reportedID, name: name, video: data["kind"] as? String == "video") { _ in
            if !forSession { JobBridgeCallKit.shared.ended(reportedID) }
            completion()
        }
    }

    private static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }

    private func registerToken() {
        guard let owner, owner == client.auth.currentSession?.user.id, let deviceToken, deviceToken != registeredToken else { return }
        registration?.cancel()
        registration = Task {
            #if DEBUG
            let environment = "sandbox"
            #else
            let environment = "production"
            #endif
            for delay in [0, 3, 15, 60] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, self.owner == owner, self.deviceToken == deviceToken else { return }
                do {
                    try await client.rpc("chat_voip_register", params: [
                        "p_device": Self.installationID.uuidString, "p_token": deviceToken, "p_environment": environment,
                        "p_owner": owner.uuidString
                    ]).execute()
                    if self.owner == owner, !Task.isCancelled { registeredToken = deviceToken }
                    return
                } catch { continue }
            }
        }
    }
}
#endif
