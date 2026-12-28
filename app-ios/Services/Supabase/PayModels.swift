import Foundation

nonisolated enum PayEnvironment: String, Decodable {
    case live, sandbox, local, disabled
    var isTest: Bool { self == .sandbox || self == .local }
}

nonisolated struct BuyerPaySettings: Decodable {
    struct Method: Decodable {
        let brand: String?
        let last4: String?
        let expiryMonth: Int?
        let expiryYear: Int?

        var name: String {
            switch brand?.lowercased() {
            case "visa": "Visa"
            case "mastercard": "Mastercard"
            case "amex": "American Express"
            case "diners": "Diners Club"
            case "jcb": "JCB"
            case "discover": "Discover"
            case "unionpay": "UnionPay"
            case "simulation": "Test-Zahlungsmittel"
            default: "Karte"
            }
        }

        var digits: String? {
            guard brand?.lowercased() != "simulation", let last4, last4.utf8.count == 4,
                  last4.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return last4
        }

        var expiry: String? {
            guard brand?.lowercased() != "simulation", let month = expiryMonth, (1...12).contains(month),
                  let year = expiryYear, (2000...9999).contains(year) else { return nil }
            return String(format: "%02d/%04d", month, year)
        }
    }

    let kind: PayEnvironment
    let buyerReady: Bool
    let pendingRemoval: Bool?
    let featureEnabled: Bool
    let setupEnabled: Bool?
    let method: Method?

    var canManage: Bool {
        kind != .disabled && pendingRemoval != true && (buyerReady || featureEnabled || setupEnabled == true)
    }
}

nonisolated struct RecipientPaySettings: Decodable {
    let kind: PayEnvironment
    let status: String
    let payoutsEnabled: Bool
    let eligibility: String?
    let featureEnabled: Bool?
    let setupEnabled: Bool?
    let canStart: Bool?
    let checkedAt: String?
    let requirementCount: Int?

    var needsParent: Bool { eligibility == "minor_review_required" && status != "ready" }

    var payoutLabel: String {
        if kind == .disabled { return "Nicht verfügbar" }
        if needsParent { return "Elternteil erforderlich" }
        switch status {
        case "ready": return payoutsEnabled ? "Aktiv" : "Eingerichtet"
        case "onboarding": return "Fortsetzen"
        case "pending": return checkedAt == nil ? "Bestätigung ausstehend" : "In Prüfung"
        case "restricted": return (requirementCount ?? 0) > 0 ? "Angaben ergänzen" : "Eingeschränkt"
        case "not_started":
            if canStart == false || (featureEnabled == false && setupEnabled != true) {
                return "Noch nicht freigeschaltet"
            }
            return canStart == true ? "Einrichten" : "Noch nicht eingerichtet"
        default: return "Status unbekannt"
        }
    }
}

nonisolated struct PayEarningsSummary: Decodable {
    struct Earnings: Decodable {
        let scope: String
        let confirmedCents: Int
        let refundedCents: Int
        let underReviewCents: Int
        let paidJobs: Int

        var jobsLabel: String {
            paidJobs == 1 ? "1 bezahlter Job" : "\(paidJobs) bezahlte Jobs"
        }
    }
    struct Payment: Decodable, Identifiable {
        let id: UUID
        let applicationId: UUID?
        let title: String
        let state: String
        let earningsCents: Int
        let startsAt: String?
        let updatedAt: String?

        var status: String {
            switch state {
            case "paid": "Bezahlt"
            case "ready": "Zahlung bereit"
            case "authorized": "Autorisiert"
            case "awaiting_confirmation": "Bestätigung ausstehend"
            case "authorization_pending", "capture_pending": "In Bearbeitung"
            case "refund_pending": "Erstattung ausstehend"
            case "refunded": "Erstattet"
            case "cancel_pending": "Stornierung ausstehend"
            case "canceled": "Storniert"
            case "review_required": "In Prüfung"
            case "failed": "Fehlgeschlagen"
            default: "Status unbekannt"
            }
        }

        var recordedDate: Date? { Self.date(updatedAt) }
        var appointment: Date? { Self.date(startsAt) }

        private static func date(_ raw: String?) -> Date? {
            guard let raw else { return nil }
            return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
                ?? (try? Date.ISO8601FormatStyle().parse(raw))
        }
    }

    let ownerId: UUID
    let kind: PayEnvironment
    let currency: String
    let earnings: Earnings
    let recentPayments: [Payment]

    // Totals cover all confirmed orders. The ten latest changes are only an excerpt.
    func belongs(to owner: UUID, in environment: PayEnvironment) -> Bool {
        ownerId == owner && kind == environment && kind != .disabled && currency == "eur"
            && earnings.scope == "confirmed_workfare_payments"
            && min(earnings.confirmedCents, earnings.underReviewCents, earnings.refundedCents, earnings.paidJobs) >= 0
            && recentPayments.count <= 10 && Set(recentPayments.map(\.id)).count == recentPayments.count
            && recentPayments.allSatisfy { $0.earningsCents >= 0 && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.title.count <= 240 }
    }
}

nonisolated enum PayOverview {
    case buyer(BuyerPaySettings)
    case recipient(RecipientPaySettings, PayEarningsSummary?)
    case guardian
    case unavailable

    var environment: PayEnvironment? {
        switch self {
        case .buyer(let settings): settings.kind
        case .recipient(let settings, _): settings.kind
        case .guardian, .unavailable: nil
        }
    }
}

nonisolated struct PayIdentity: Equatable {
    let owner: UUID
    let role: String
}

nonisolated enum PaymentIssue: String, CaseIterable {
    case amount = "payment_amount"
    case missing = "payment_missing"
    case status = "payment_status"
    case unknown = "payment_unknown"
    case other = "payment_other"

    var title: String {
        switch self {
        case .amount: "Betrag stimmt nicht"
        case .missing: "Zahlung fehlt"
        case .status: "Status unklar"
        case .unknown: "Zahlung nicht erkannt"
        case .other: "Anderer Grund"
        }
    }
}

nonisolated struct PaymentReportDraft {
    static let limit = 1000
    var requestID = UUID()
    var issue: PaymentIssue?
    var text = ""
    var details: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isValid: Bool {
        guard let issue else { return false }
        return details.unicodeScalars.count <= Self.limit && (issue != .other || !details.isEmpty)
    }
}

nonisolated struct PaymentReceipt: Decodable {
    enum Status: String, Decodable { case none, open, closed }
    let ok: Bool
    let ownerId: UUID?
    let paymentId: UUID?
    let reportId: UUID?
    let status: Status?
    let created: Bool?
    let error: String?

    func matches(owner: UUID, payment: UUID, submitted: Bool) -> Bool {
        guard ok, ownerId == owner, paymentId == payment, let status else { return false }
        if status == .none { return !submitted && reportId == nil }
        return reportId != nil
    }
}
