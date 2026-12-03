#if os(iOS)
import Combine
import Supabase
import UIKit
import UserNotifications

nonisolated enum ChatPushPreview: String, CaseIterable, Decodable {
    case `private`, sender, full

    var title: String {
        switch self {
        case .private: "Nur Hinweis"
        case .sender: "Name"
        case .full: "Name und Nachricht"
        }
    }
}

private nonisolated struct PushPreferences: Decodable {
    let enabled: Bool
    let preview: ChatPushPreview
}

@MainActor
final class JobBridgeNotifications: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = JobBridgeNotifications()

    @Published private(set) var permission: UNAuthorizationStatus = .notDetermined
    @Published private(set) var enabled: Bool?
    @Published private(set) var preview: ChatPushPreview = .private
    @Published private(set) var saving = false
    @Published private(set) var error: String?
    @Published private(set) var pending: PushDestination?

    private let client = JobBridgeSupabaseClient.shared
    private let center = UNUserNotificationCenter.current()
    private var owner: UUID?
    private var token: String?
    private var registeredToken: String?
    private var registration: Task<Void, Never>?
    private var refreshID = UUID()
    private var visibleChat: PushDestination.Target?
    private var isInboxVisible = false

    private var authenticatedUser: UUID? {
        guard let session = client.auth.currentSession, !session.isExpired else { return nil }
        return session.user.id
    }

    func launch() { center.delegate = self }

    func configure(for user: UUID?) async {
        if owner != user || user == nil { CommunicationContext.write(nil) }
        if owner != user {
            registration?.cancel()
            registeredToken = nil
            let previous = owner
            owner = user
            enabled = nil
            saving = false
            preview = .private
            error = nil
            visibleChat = nil
            if previous != nil {
                UIApplication.shared.unregisterForRemoteNotifications()
                center.removeAllDeliveredNotifications()
            }
            if let recipient = pending?.recipient, let user, recipient != user { pending = nil }
        }
        guard let user, !saving else { return }
        await refresh(user)
    }

    var hasPermission: Bool { [.authorized, .provisional, .ephemeral].contains(permission) }

    func refresh(_ user: UUID) async {
        guard owner == user, authenticatedUser == user, !saving else { return }
        let ticket = UUID()
        refreshID = ticket
        let status = await center.notificationSettings().authorizationStatus
        guard refreshID == ticket, owner == user else { return }
        permission = status
        do {
            let prefs: PushPreferences = try await client.rpc("chat_push_preferences").execute().value
            guard refreshID == ticket, owner == user, !saving else { return }
            enabled = prefs.enabled
            preview = prefs.preview
            CommunicationContext.write(prefs.enabled && hasPermission ? .init(owner: user, preview: prefs.preview.rawValue) : nil)
            error = nil
            if prefs.enabled, hasPermission { UIApplication.shared.registerForRemoteNotifications() }
            if !hasPermission, registeredToken != nil { await unregister(user) }
        } catch {
            if refreshID == ticket, owner == user { self.error = "Die Mitteilungseinstellungen konnten nicht geladen werden." }
        }
    }

    func setEnabled(_ newValue: Bool) async {
        guard let user = owner, authenticatedUser == user, !saving else { return }
        refreshID = UUID()
        saving = true
        defer { if owner == user { saving = false } }
        do {
            if newValue {
                let allowed = try await center.requestAuthorization(options: [.alert, .sound])
                let status = await center.notificationSettings().authorizationStatus
                guard owner == user else { return }
                permission = status
                guard allowed else { return }
            }
            guard owner == user, authenticatedUser == user else { return }
            try await client.rpc("chat_push_set_preferences", params: ["p_enabled": AnyJSON.bool(newValue), "p_owner": .string(user.uuidString)]).execute()
            guard owner == user else { return }
            enabled = newValue
            CommunicationContext.write(newValue ? .init(owner: user, preview: preview.rawValue) : nil)
            error = nil
            if newValue { UIApplication.shared.registerForRemoteNotifications() }
            else { await unregister(user) }
        } catch {
            if owner == user { self.error = "Die Einstellung konnte nicht gespeichert werden. Versuche es erneut." }
        }
    }

    func setPreview(_ value: ChatPushPreview) async {
        guard let user = owner, authenticatedUser == user, !saving else { return }
        refreshID = UUID()
        saving = true
        defer { if owner == user { saving = false } }
        do {
            try await client.rpc("chat_push_set_preview", params: ["p_preview": value.rawValue, "p_owner": user.uuidString]).execute()
            if owner == user {
                preview = value
                CommunicationContext.write(enabled == true ? .init(owner: user, preview: value.rawValue) : nil)
                error = nil
            }
        } catch {
            if owner == user { self.error = "Die Nachrichtenvorschau konnte nicht gespeichert werden." }
        }
    }

    func receivedToken(_ data: Data) {
        let value = data.map { String(format: "%02x", $0) }.joined()
        token = value
        guard let user = owner, user == authenticatedUser, enabled == true,
              hasPermission, registeredToken != value else { return }
        guard let installation = PushInstallation.id else { registrationFailed(); return }
        registration?.cancel()
        registration = Task {
            #if DEBUG
            let environment = "sandbox"
            #else
            let environment = "production"
            #endif
            var params = ["p_device": installation.uuidString, "p_owner": user.uuidString,
                          "p_token": value, "p_environment": environment]
            if let previous = PushInstallation.lastToken(environment: environment), previous != value {
                params["p_previous_token"] = previous
            }
            for delay in [0, 3, 15, 60] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, self.owner == user, self.enabled == true, self.token == value else { return }
                do {
                    try await client.rpc("chat_push_register", params: params).execute()
                    if !Task.isCancelled, owner == user {
                        PushInstallation.remember(token: value, environment: environment)
                        registeredToken = value
                        error = nil
                    }
                    return
                } catch {
                    if delay == 60, !Task.isCancelled, owner == user { registrationFailed() }
                }
            }
        }
    }

    func registrationFailed() {
        if owner != nil, enabled == true { error = "Dieses iPhone konnte noch nicht für Mitteilungen registriert werden." }
    }

    private func unregister(_ user: UUID) async {
        registration?.cancel()
        await registration?.value
        guard owner == user else { return }
        registeredToken = nil
        UIApplication.shared.unregisterForRemoteNotifications()
        guard authenticatedUser == user, let installation = PushInstallation.id else { return }
        _ = try? await client.rpc("chat_push_unregister", params: ["p_device": installation, "p_owner": user]).execute()
    }

    func signOut() async {
        CommunicationContext.write(nil)
        guard let user = owner else { return }
        refreshID = UUID()
        saving = true
        enabled = false
        await unregister(user)
        pending = nil
        center.removeAllDeliveredNotifications()
        owner = nil
        token = nil
        visibleChat = nil
        saving = false
    }

    func inboxVisible(_ visible: Bool) {
        isInboxVisible = visible
        if visible { removeVisibleChatNotifications() }
    }

    func chatVisible(_ conversation: MemberConversation, visible: Bool) {
        let target = PushDestination.Target.chat(id: conversation.id, direct: conversation.isDirect)
        if visible {
            visibleChat = target
            removeVisibleChatNotifications()
        } else if visibleChat == target { visibleChat = nil }
    }

    func removeVisibleChatNotifications() {
        guard isInboxVisible, let target = visibleChat, let user = owner,
              UIApplication.shared.applicationState == .active else { return }
        Task {
            let notices = await center.deliveredNotifications()
            guard self.owner == user, self.visibleChat == target, self.isInboxVisible else { return }
            let ids = notices.compactMap { notice -> String? in
                guard let destination = PushDestination(notice.request.content.userInfo),
                      destination.recipient == user, destination.target == target else { return nil }
                return notice.request.identifier
            }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    func markOpened(_ destination: PushDestination) async {
        guard authenticatedUser == destination.recipient else { return }
        _ = try? await client.rpc("mark_notification_read", params: ["p_notification_id": destination.id]).execute()
    }

    func mayOpen(_ destination: PushDestination) -> Bool {
        let session = client.auth.currentSession
        return destination.isAuthorized(currentUser: session?.user.id, sessionExpired: session?.isExpired ?? true)
    }

    func consume(_ destination: PushDestination) {
        if pending == destination { pending = nil }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        guard let target = PushDestination(notification.request.content.userInfo),
              target.recipient == owner, mayOpen(target), enabled != false else { return [] }
        if isInboxVisible, visibleChat == target.target, UIApplication.shared.applicationState == .active { return [] }
        return [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let destination = PushDestination(response.notification.request.content.userInfo) else { return }
        if let signedIn = client.auth.currentSession?.user.id, signedIn != destination.recipient { return }
        // On cold launch authentication can finish after the notification response.
        // HomeView resolves the destination only for the matching signed-in account.
        pending = destination
    }
}
#endif
