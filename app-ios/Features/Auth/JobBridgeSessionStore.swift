import Combine
import Foundation
import Supabase
#if os(iOS)
import UIKit
#endif

@MainActor
final class JobBridgeSessionStore: ObservableObject {
    @Published private var user: User?
    @Published private(set) var route = SessionRoute<UUID>()
    @Published private(set) var profile: MemberProfile?
    @Published private(set) var profileUnavailable = false
    @Published private(set) var isSigningOut = false

    private let client: SupabaseClient

    init(client: SupabaseClient = JobBridgeSupabaseClient.shared) {
        self.client = client
        // Avoid committing to the welcome screen until the initial auth event.
        if client.auth.currentSession != nil { syncSession() }
    }

    var userID: UUID? {
        guard case .member(let id) = route.state else { return nil }
        return id
    }

    // Keep an already open tab mounted during a refresh, hidden until the SDK returns a valid session.
    var mountedUserID: UUID? { user?.id }
    var email: String? { user?.email }

    var displayName: String? {
        if let name = profile?.fullName?.nonEmptyName { return name }
        guard let user else { return nil }
        return ["full_name", "name", "display_name", "first_name"]
            .compactMap { user.userMetadata[$0]?.stringValue?.nonEmptyName }
            .first
    }

    var avatarURL: URL? {
        let value = profile == nil ? user?.userMetadata["avatar_url"]?.stringValue : profile?.avatar
        guard let address = value?.nonEmptyName else { return nil }
        if address.hasPrefix("/"), !address.hasPrefix("//") {
            return URL(string: address, relativeTo: JobBridgeWeb.app)?.absoluteURL
        }
        guard let url = URL(string: address), url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    func observeAuth() async {
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            // Events can queue during sign-out or a new sign-in. Read the current SDK session.
            syncSession()
        }
    }

    func checkOnReturn() {
        guard !isSigningOut, route.state != .checking else { return }
        syncSession()
    }

    private func syncSession() {
        let session = client.auth.currentSession
        var next = route
        if let session {
            if user?.id != session.user.id { setUser(nil) }
            if session.isExpired {
                next.observe(.renewable(session.user.id))
            } else {
                setUser(session.user)
                next.observe(.valid(session.user.id))
            }
        } else if isSigningOut {
            setUser(nil)
            next.observe(.signedOut)
        } else if !canReadSession {
            next.observe(.inaccessible)
        } else {
            setUser(nil)
            next.observe(.empty)
        }
        if next.state != route.state || next.refresh != route.refresh { route = next }
    }

    private var canReadSession: Bool {
        #if os(iOS)
        UIApplication.shared.isProtectedDataAvailable
        #else
        true
        #endif
    }

    func restore(_ request: SessionRoute<UUID>.Request) async {
        guard route.refresh == request else { return }
        // Supabase shares any automatic refresh already in flight with this request.
        do {
            _ = try await client.auth.session
        } catch {
            // Recoverable failures retain the local session. Definitive revocations clear it.
        }
        guard !Task.isCancelled, route.refresh == request else { return }
        if let stored = client.auth.currentSession, stored.user.id == request.account, stored.isExpired {
            route.finish(request, result: .unavailable)
        } else {
            // Re-read storage to handle an intervening sign-out, account change or refresh event.
            syncSession()
        }
    }

    private func setUser(_ account: User?) {
        if user?.id != account?.id {
            profile = nil
            profileUnavailable = false
        }
        if user != account { user = account }
    }

    func signIn(email: String, password: String) async throws {
        _ = try await client.auth.signIn(
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password
        )
        syncSession()
    }

    func signOut() async throws {
        guard !isSigningOut else { return }
        isSigningOut = true
        defer {
            syncSession()
            isSigningOut = false
        }
        #if os(iOS)
        await JobBridgeNotifications.shared.signOut()
        await JobBridgeVoIP.current?.removeRegistration()
        #endif
        do {
            try await client.auth.signOut(scope: .local)
        } catch {
            // The SDK clears this device's stored session before contacting the server.
            if let current = client.auth.currentSession {
                #if os(iOS)
                await JobBridgeNotifications.shared.configure(for: current.user.id)
                JobBridgeVoIP.current?.configure(for: current.user.id)
                #endif
                throw error
            }
        }
    }

    func loadProfile() async {
        guard let id = user?.id else { return }
        profileUnavailable = false
        do {
            let response: MemberProfile = try await client.from("profiles")
                .select("fullName:full_name,avatar:avatar_url,marketID:market_id,accountType:account_type,city,lat,lng,bio,skills,interests,availability:availability_note,street,houseNumber:house_number,zip,companyName:company_name,providerKind:provider_kind,country,joined:created_at,verification:provider_verification_status")
                .eq("id", value: id)
                .single()
                .execute().value
            guard !Task.isCancelled, user?.id == id else { return }
            profile = response
        } catch {
            guard !Task.isCancelled, user?.id == id else { return }
            profileUnavailable = true
        }
    }

    static func loginMessage(for error: Error) -> String {
        if let auth = error as? AuthError {
            switch auth.errorCode {
            case .invalidCredentials: return "E-Mail-Adresse oder Passwort ist falsch."
            case .emailNotConfirmed: return "Bestätige zuerst deine E-Mail-Adresse auf der Website."
            case .overRequestRateLimit: return "Zu viele Versuche. Warte einen Moment und versuche es erneut."
            case .userBanned: return "Dieses Konto ist gesperrt. Wende dich an den Support."
            case .requestTimeout: return "Die Anmeldung hat zu lange gedauert. Versuche es erneut."
            default: break
            }
        }
        if error is URLError {
            return "Die Verbindung ist unterbrochen. Prüfe deinen Internetzugang und versuche es erneut."
        }
        return "Die Anmeldung ist gerade nicht möglich. Versuche es erneut."
    }
}

nonisolated struct MemberProfile: Decodable, Hashable, Sendable {
    let fullName: String?
    let avatar: String?
    let marketID: UUID?
    let accountType: String?
    let city: String?
    let lat: Double?
    let lng: Double?
    var bio: String?
    var skills: String?
    var interests: String?
    var availability: String?
    var street: String?
    var houseNumber: String?
    var zip: String?
    var companyName: String?
    var providerKind: String?
    var country: String?
    var joined: Date?
    var verification: String?
    var isProvider: Bool { accountType == "job_provider" }
}

private extension String {
    var nonEmptyName: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
