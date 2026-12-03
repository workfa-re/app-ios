import Foundation

nonisolated enum ApplePushEnvironment: String {
    case sandbox, production

    static let current: Self? = {
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        guard let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else {
            // Apple removes the provisioning profile when distributing the app.
            return .production
        }
        guard let data = try? Data(contentsOf: profile) else { return nil }
        return Self(provisioningProfile: data)
        #endif
    }()

    init?(provisioningProfile data: Data) {
        // The CMS envelope contains the profile's property list, including its APNs entitlement.
        guard let start = data.range(of: Data("<plist".utf8))?.lowerBound,
              let end = data.range(of: Data("</plist>".utf8), in: start..<data.endIndex)?.upperBound,
              let profile = try? PropertyListSerialization.propertyList(from: data[start..<end], format: nil) as? [String: Any],
              let entitlements = profile["Entitlements"] as? [String: Any] else { return nil }
        switch entitlements["aps-environment"] as? String {
        case "development": self = .sandbox
        case "production": self = .production
        default: return nil
        }
    }
}
