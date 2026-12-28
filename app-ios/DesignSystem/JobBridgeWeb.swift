import Foundation

/// Public pages and authenticated resources have separate origins. Short links are never API endpoints.
nonisolated enum JobBridgeWeb {
    static let website = URL(string: "https://jobbridge.app")!
    static let app = URL(string: "https://my.jobbridge.app")!
    static let registration = app.appending(path: "/").appending(queryItems: [.init(name: "authMode", value: "signup")])
    static let passwordRecovery = app.appending(path: "auth/forgot-password")
    static let help = website.appending(path: "kontakt")
    static let howItWorks = website.appending(path: "plattform")
    static let supportAddress = "support@jobbridge.team"
    static let support = URL(string: "mailto:\(supportAddress)")!
    static let imprint = app.appending(path: "legal/impressum")
    static let privacy = app.appending(path: "legal/datenschutz")
    static let createOffer = app.appending(path: "app-home/offers/new")
    static let payments = app.appending(path: "app-home/settings/payments")
    static let method = URL(string: "#payment-method-title", relativeTo: payments)!.absoluteURL
    static let membership = app.appending(path: "app-home/settings/membership")
    static let guardian = app.appending(path: "guardian/access")

    // Old messages and signed media keep their original URLs. Never trust wildcard subdomains.
    static func isAppURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
              let host = url.host?.lowercased() else { return false }
        return host == app.host || host == "app.workfa.re" || host == "app.jobbridge.app"
    }

    static func meetingID(in url: URL) -> UUID? {
        guard url.query == nil, url.fragment == nil, url.port == nil,
              url.user == nil, url.password == nil,
              let id = UUID(uuidString: url.lastPathComponent) else { return nil }
        if url.scheme == "jobbridge" && url.host == "meeting" {
            return url.path == "/" + url.lastPathComponent ? id : nil
        }
        guard isAppURL(url), url.path == "/app-home/meeting/" + url.lastPathComponent else { return nil }
        return id
    }

    static func invitationID(_ message: String) -> UUID? {
        let prefix = "Zum Anruf beitreten\n"
        guard message.hasPrefix(prefix) else { return nil }
        let source = String(message.dropFirst(prefix.count))
        guard let url = URL(string: source), let host = url.host, isAppURL(url),
              source == "https://" + host + "/app-home/meeting/" + url.lastPathComponent else { return nil }
        return meetingID(in: url)
    }
}
