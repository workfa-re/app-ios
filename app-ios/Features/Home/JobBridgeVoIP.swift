#if os(iOS)
import OSLog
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
    private var registeredAt = Date.distantPast
    private var registeringToken: String?
    private var deviceToken: String?
    private var registration: Task<Void, Never>?
    private let client = JobBridgeSupabaseClient.shared
    private let deliveryLog = Logger(subsystem: "me.rezan.jobbridge", category: "CallDelivery")

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Self.current = self
        JobBridgeNotifications.shared.launch()
        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        self.registry = registry
        refreshRegistration()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        JobBridgeNotifications.shared.receivedToken(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        JobBridgeNotifications.shared.registrationFailed()
    }

    func refreshRegistration() {
        // A cached session can refresh its access token while the phone is locked.
        configure(for: client.auth.currentSession?.user.id)
    }

    func configure(for user: UUID?) {
        if owner != user {
            registration?.cancel()
            registeringToken = nil
            registeredToken = nil
            owner = user
        }
        registry?.desiredPushTypes = user == nil ? [] : [.voIP]
        if let token = registry?.pushToken(for: .voIP) { deviceToken = Self.hex(token) }
        registerToken()
    }

    func removeRegistration() async {
        registration?.cancel()
        registeringToken = nil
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
        registeringToken = nil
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
        let background = UIApplication.shared.applicationState == .background
        deliveryLog.info("Incoming VoIP push. Background: \(background, privacy: .public), account matched: \(forSession, privacy: .public)")
        if forSession { ChatCallCenter.shared.useSystemRinger(for: reportedID) }
        JobBridgeCallKit.shared.reportNewIncomingCall(id: reportedID, name: name, video: data["kind"] as? String == "video") { [deliveryLog] error in
            if let error {
                deliveryLog.error("CallKit rejected incoming push. Code: \((error as NSError).code, privacy: .public)")
            } else {
                deliveryLog.info("CallKit accepted incoming push.")
            }
            if !forSession { JobBridgeCallKit.shared.ended(reportedID) }
            completion()
        }
    }

    private static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }

    private func registerToken() {
        guard let owner, owner == client.auth.currentSession?.user.id, let deviceToken,
              let environment = ApplePushEnvironment.current?.rawValue,
              deviceToken != registeringToken,
              deviceToken != registeredToken || Date.now.timeIntervalSince(registeredAt) >= 86400 else { return }
        registration?.cancel()
        registeringToken = deviceToken
        registration = Task {
            var retryDelay = 3
            while !Task.isCancelled, self.owner == owner, self.deviceToken == deviceToken {
                do {
                    try await client.rpc("chat_voip_register", params: [
                        "p_device": Self.installationID.uuidString, "p_token": deviceToken, "p_environment": environment,
                        "p_owner": owner.uuidString
                    ]).execute()
                    guard !Task.isCancelled, self.owner == owner, self.deviceToken == deviceToken else { return }
                    registeredToken = deviceToken
                    registeringToken = nil
                    registeredAt = .now
                    return
                } catch {
                    do { try await Task.sleep(for: .seconds(retryDelay)) } catch { return }
                    retryDelay = min(retryDelay * 3, 300)
                }
            }
        }
    }
}
#endif
