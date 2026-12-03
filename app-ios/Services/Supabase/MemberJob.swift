import CoreLocation
import Foundation

nonisolated struct JobCreator: Decodable, Hashable {
    let job_id: UUID
    var creator_id: UUID?
    let company_name: String?
    let full_name: String?
    let avatar_url: String?
    let city: String?
    let bio: String?
    let provider_verification_status: String?
    let is_staff: Bool?
    var country: String?
    var created_at: Date?

    var name: String {
        [company_name, full_name].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "Auftraggeber"
    }

    var initials: String {
        name.split(whereSeparator: \.isWhitespace).prefix(2)
            .compactMap { $0.first(where: { $0.isLetter || $0.isNumber }) }
            .map { String($0).uppercased() }.joined()
    }

    var photoURL: URL? {
        guard let avatar_url, !avatar_url.isEmpty, !avatar_url.hasPrefix("//"),
              let url = URL(string: avatar_url, relativeTo: URL(string: "https://app.workfa.re"))?.absoluteURL,
              url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }
}

nonisolated struct MemberJob: Decodable, Identifiable, Hashable {
    struct ActiveApplication: Decodable, Hashable {
        let id: UUID
        let status: String
        let is_primary: Bool
        let conversation_state: String
    }

    let id: UUID
    let title: String
    let description: String?
    let place: String?
    let wage: Decimal?
    let payment: String?
    let category: String?
    let kind: String?
    let recurrence: String?
    let status: String?
    let reach: String?
    let active: [ActiveApplication]?
    let published: Date?
    let marketID: UUID?
    let latitude: Double?
    let longitude: Double?
    var creator: JobCreator?
    var marketName: String?
    var completedAt: Date?
    var filledBy: UUID?
    // Optional on older API schemas and on offers published without a photo.
    var preview_image_url: String?
    var photo_ids: [UUID]?

    var photoURLs: [URL] {
        let base = URL(string: "https://app.workfa.re/api/jobs/photos/")!
        let gallery = (photo_ids ?? []).prefix(3).map { base.appendingPathComponent($0.uuidString.lowercased()) }
        if !gallery.isEmpty { return gallery }
        return legacyPhotoURL.map { [$0] } ?? []
    }

    var photoURL: URL? { photoURLs.first }

    private var legacyPhotoURL: URL? {
        guard let source = preview_image_url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !source.isEmpty, !source.hasPrefix("//"),
              let url = URL(string: source, relativeTo: URL(string: "https://app.workfa.re/"))?.absoluteURL,
              url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    var amount: String? {
        guard let wage, wage >= 0 else { return nil }
        return wage.formatted(.currency(code: "EUR").locale(Locale(identifier: "de_DE")).precision(.fractionLength(0...2)))
    }
    var unit: String { payment == "fixed" ? "pauschal" : "/ Std." }
    var location: String? {
        [place, marketName].compactMap { value in
            value?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.first { !$0.isEmpty && $0 != "Privatadresse" }
    }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    func distance(from profile: MemberProfile) -> String? {
        guard let coordinate, let lat = profile.lat, let lng = profile.lng,
              CLLocationCoordinate2DIsValid(.init(latitude: lat, longitude: lng)) else { return nil }
        let point = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let kilometers = point.distance(from: CLLocation(latitude: lat, longitude: lng)) / 1000
        return kilometers.formatted(.number.locale(Locale(identifier: "de_DE")).precision(.fractionLength(1))) + " km"
    }

    func locationLine(for profile: MemberProfile) -> String {
        guard !profile.isProvider, let distance = distance(from: profile) else {
            return location ?? (coordinate == nil ? "Ort nach Absprache" : "Ungefähre Lage")
        }
        let length = distance.replacingOccurrences(of: " ", with: " ")
        return location.map { $0 + " · " + length } ?? length + " entfernt"
    }

    var rhythm: String {
        guard kind == "recurring" else { return "Einmaliger Auftrag" }
        switch recurrence {
        case "weekly": return "Wöchentlich"
        case "biweekly": return "Alle zwei Wochen"
        case "monthly": return "Monatlich"
        default: return "Regelmäßig nach Absprache"
        }
    }

    var offerStatus: String? {
        if let latest = active?.first, status != "draft", status != "closed" {
            return latest.status == "accepted" ? "Vereinbart" : "Reserviert"
        }
        return statusLabel
    }

    var reachLabel: String? {
        switch reach {
        case "extended": return "Überregional"
        case "internal_rheinbach", "local": return marketName.map { "Lokal in " + $0 } ?? "Lokal"
        default: return nil
        }
    }

    var statusLabel: String? {
        switch status {
        case "draft": "Entwurf"
        case "open": "Aktiv"
        case "closed": "Archiviert"
        case "reviewing": "In Prüfung"
        case "filled": "Vergeben"
        case "reserved": "Reserviert"
        default: nil
        }
    }

    var artwork: (label: String, symbol: String) {
        switch category {
        case "garden": ("Gartenarbeit", "leaf")
        case "household": ("Haushaltshilfe", "sparkles")
        case "babysitting": ("Babysitting", "figure.and.child.holdinghands")
        case "tutoring": ("Nachhilfe", "book")
        case "it_help": ("IT-Hilfe", "laptopcomputer.and.iphone")
        case "moving": ("Umzug & Tragen", "shippingbox")
        case "pets": ("Haustierbetreuung", "pawprint")
        case "shopping": ("Einkaufshilfe", "basket")
        default: ("Sonstiges", "briefcase")
        }
    }
}
