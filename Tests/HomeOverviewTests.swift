// From the repository root on macOS:
// swiftc -swift-version 6 -default-isolation MainActor app-ios/Services/Supabase/{PayModels,JobDiscovery}.swift app-ios/Features/Home/PayOverviewStore.swift Tests/HomeOverviewTests.swift -o /tmp/HomeOverviewTests && /tmp/HomeOverviewTests
import Foundation

@main
struct HomeOverviewTests {
    static func main() async throws {
        try summaries()
        try paymentSettings()
        try paymentReports()
        discovery()
        await switchingAccounts()
        await loadAndRetry()
        print("HomeOverviewTests passed")
    }

    private static func summaries() throws {
        let owner = UUID()
        let payment = """
        {"id":"\(UUID())","applicationId":"\(UUID())","state":"paid","earningsCents":1250,"title":"Hecke schneiden",
         "startsAt":"2026-03-19T13:00:00+01:00","updatedAt":"2026-03-19T13:31:17.924+00:00"}
        """
        let json = """
        {"ownerId":"\(owner)","kind":"live","currency":"eur","recentPayments":[\(payment)],
         "earnings":{"scope":"confirmed_workfare_payments","confirmedCents":1250,"paidJobs":1,"refundedCents":0,"underReviewCents":0}}
        """
        func decode(_ text: String) throws -> PayEarningsSummary {
            try JSONDecoder().decode(PayEarningsSummary.self, from: Data(text.utf8))
        }
        let summary = try decode(json)
        precondition(summary.belongs(to: owner, in: .live))
        precondition(!summary.belongs(to: UUID(), in: .live))
        precondition(!summary.belongs(to: owner, in: .sandbox))
        precondition(summary.earnings.jobsLabel == "1 bezahlter Job")
        let first = summary.recentPayments[0]
        precondition(first.applicationId != nil && first.appointment != nil && first.recordedDate != nil)
        precondition(first.status == "Bezahlt")
        let tooMany = (0...10).map { _ in
            payment.replacingOccurrences(of: first.id.uuidString, with: UUID().uuidString)
        }.joined(separator: ",")
        for (original, invalid) in [
            ("eur", "usd"), ("confirmed_workfare_payments", "unverified"),
            ("\"confirmedCents\":1250", "\"confirmedCents\":-1"),
            ("\"earningsCents\":1250", "\"earningsCents\":-1"), ("\"paidJobs\":1", "\"paidJobs\":-1"),
            (payment, payment + "," + payment), (payment, tooMany)
        ] {
            let other = try decode(json.replacingOccurrences(of: original, with: invalid))
            precondition(!other.belongs(to: owner, in: .live))
        }
        let empty = try decode(json.replacingOccurrences(of: payment, with: "")
            .replacingOccurrences(of: "\"confirmedCents\":1250", with: "\"confirmedCents\":0")
            .replacingOccurrences(of: "\"paidJobs\":1", with: "\"paidJobs\":0"))
        precondition(empty.belongs(to: owner, in: .live) && empty.earnings.confirmedCents == 0)
        let unknown = try decode(json.replacingOccurrences(of: "\"paid\"", with: "\"other\""))
        precondition(unknown.recentPayments[0].status == "Status unbekannt")
    }

    private static func paymentSettings() throws {
        let method = BuyerPaySettings.Method(brand: "visa", last4: "0018", expiryMonth: 3, expiryYear: 2030)
        precondition(method.digits == "0018" && method.expiry == "03/2030")
        for number in ["001", "00123", "A002", "１２３４"] {
            let invalid = BuyerPaySettings.Method(brand: "visa", last4: number, expiryMonth: 13, expiryYear: 2030)
            precondition(invalid.digits == nil && invalid.expiry == nil)
        }
        let simulated = BuyerPaySettings.Method(brand: "simulation", last4: "0000", expiryMonth: 3, expiryYear: 2030)
        precondition(simulated.digits == nil && simulated.expiry == nil)
        let removing = BuyerPaySettings(kind: .live, buyerReady: true, pendingRemoval: true,
                                        featureEnabled: true, setupEnabled: true, method: method)
        precondition(!removing.canManage)
        let child = try JSONDecoder().decode(RecipientPaySettings.self, from: Data("""
        {"kind":"sandbox","eligibility":"minor_review_required","status":"not_started","payoutsEnabled":false}
        """.utf8))
        precondition(child.kind.isTest && child.needsParent && child.payoutLabel == "Elternteil erforderlich")
    }

    private static func paymentReports() throws {
        let owner = UUID(), payment = UUID(), ticket = UUID()
        var draft = PaymentReportDraft()
        precondition(!draft.isValid)
        draft.issue = .other
        draft.text = "   \n"
        precondition(!draft.isValid)
        draft.text = String(repeating: "ä", count: 1000)
        precondition(draft.isValid)
        draft.text += "!"
        precondition(!draft.isValid)
        draft.issue = .status
        draft.text = ""
        precondition(draft.isValid)
        func decode(_ fields: String) throws -> PaymentReceipt {
            let payload = """
            {"ok":true,"ownerId":"\(owner)","paymentId":"\(payment)",\(fields)}
            """
            return try JSONDecoder().decode(PaymentReceipt.self, from: Data(payload.utf8))
        }
        let empty = try decode("\"status\":\"none\"")
        precondition(empty.matches(owner: owner, payment: payment, submitted: false))
        precondition(!empty.matches(owner: owner, payment: payment, submitted: true))
        let missingID = try decode("\"status\":\"open\"")
        precondition(!missingID.matches(owner: owner, payment: payment, submitted: true))
        for status in ["open", "closed"] {
            let receipt = try decode("\"status\":\"\(status)\",\"reportId\":\"\(ticket)\",\"created\":false")
            precondition(receipt.matches(owner: owner, payment: payment, submitted: true))
            precondition(!receipt.matches(owner: UUID(), payment: payment, submitted: true))
            precondition(!receipt.matches(owner: owner, payment: UUID(), submitted: true))
        }
    }

    private static func discovery() {
        let search = JobDiscovery(text: "  Äpfel & Birnen_(42)%* ")
        precondition(search.titlePattern == "*Äpfel*Birnen*42*")
        precondition(JobDiscovery(text: "(),*%").titlePattern == nil)
        precondition(!JobDiscovery(text: "  ").isFiltered)
        precondition(JobDiscovery(text: String(repeating: "x", count: 100)).titlePattern?.count == 74)
        let filters = JobFilters(category: .garden, frequency: .once, pricing: .hourly)
        precondition(filters.labels == ["Gartenarbeit", "Einmalig", "Pro Stunde"])
        precondition(JobDiscovery(filters: filters).isFiltered)
    }

    private static func switchingAccounts() async {
        let old = PayIdentity(owner: UUID(), role: "job_seeker")
        let new = PayIdentity(owner: UUID(), role: "guardian")
        var suspended: CheckedContinuation<PayOverview, Never>?
        let store = PayOverviewStore { identity in
            if identity == old { return await withCheckedContinuation { suspended = $0 } }
            return .guardian
        }
        let late = Task { await store.bind(old) }
        while suspended == nil { await Task.yield() }
        await store.bind(new)
        suspended?.resume(returning: .unavailable)
        await late.value
        guard case .loaded(.guardian) = store.visibleState(for: new),
              case .loading = store.visibleState(for: old),
              case .loading = store.visibleState(for: PayIdentity(owner: new.owner, role: old.role))
        else { preconditionFailure("An older response must never replace a new account") }
        await store.bind(nil)
        guard case .loading = store.visibleState(for: new) else { preconditionFailure("Signed out") }
    }

    private static func loadAndRetry() async {
        var requests = 0
        let store = PayOverviewStore { _ in
            requests += 1
            if requests == 1 { throw URLError(.notConnectedToInternet) }
            try await Task.sleep(for: .milliseconds(50))
            return .guardian
        }
        let identity = PayIdentity(owner: UUID(), role: "guardian")
        await store.bind(identity)
        guard case .failed = store.visibleState(for: identity) else { preconditionFailure("Expected error") }
        async let first: Void = store.refresh()
        async let second: Void = store.refresh()
        _ = await (first, second)
        await store.bind(identity)
        precondition(requests == 2)
        guard case .loaded(.guardian) = store.visibleState(for: identity) else { preconditionFailure("Expected retry") }
    }
}
