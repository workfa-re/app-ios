// From the repository root on macOS:
// swiftc -swift-version 6 -default-isolation MainActor app-ios/Services/Supabase/{PayModels,JobDiscovery}.swift app-ios/Features/Home/PayOverviewStore.swift Tests/HomeOverviewTests.swift -o /tmp/HomeOverviewTests && /tmp/HomeOverviewTests
import Foundation

@main
struct HomeOverviewTests {
    static func main() async throws {
        try summaries()
        discovery()
        await switchingAccounts()
        await loadAndRetry()
        print("HomeOverviewTests passed")
    }

    private static func summaries() throws {
        let owner = UUID()
        let id = UUID()
        func job(_ state: String = "paid", _ cents: Int = 1250, _ name: String = "Hecke schneiden", id: UUID = UUID()) -> String {
            """
            {"id":"\(id)","state":"\(state)","earningsCents":\(cents),"title":"\(name)",
             "startsAt":"2026-03-19T13:00:00+01:00","updatedAt":"2026-03-22T13:31:17.924+00:00"}
            """
        }
        let paid = job(id: id)
        let mixed = [job("canceled"), job("review_required"), paid, job("refunded"), job("unknown")]
        func read(_ rows: [String] = [], total: Int = 7800, count: Int = 3, kind: String = "live",
                  currency: String = "eur", scope: String = "confirmed_workfare_payments", forOtherUser: Bool = false) throws -> EarningsSummary? {
            let json = """
            {"ownerId":"\(owner)","kind":"\(kind)","currency":"\(currency)","recentPayments":[\(rows.joined(separator: ","))],
             "earnings":{"scope":"\(scope)","confirmedCents":\(total),"paidJobs":\(count),"refundedCents":980,"underReviewCents":350}}
            """
            return try JSONDecoder().decode(EarningsResponse.self, from: Data(json.utf8)).summary(for: forOtherUser ? UUID() : owner)
        }

        guard let summary = try read(mixed), let first = summary.recentJobs.first else {
            preconditionFailure("Missing paid job")
        }
        precondition(summary.totalCents == 7800 && summary.paidJobs == 3 && !summary.isTest)
        precondition(summary.jobsLabel == "3 bezahlte Jobs" && summary.recentJobs.count == 1)
        precondition(first.id == id && first.cents == 1250 && first.title == "Hecke schneiden")
        precondition(first.date == ISO8601DateFormatter().date(from: "2026-03-19T12:00:00Z"))

        let empty = try read(total: 0, count: 0)
        let sandbox = try read([paid], total: 1250, count: 1, kind: "sandbox")
        let older = try read((0..<10).map { _ in job("canceled") })
        let local = try read(kind: "local")
        precondition(empty?.jobsLabel == "0 bezahlte Jobs" && empty?.totalCents == 0)
        precondition(sandbox?.jobsLabel == "1 bezahlter Job" && sandbox?.isTest == true)
        precondition(older?.recentJobs.isEmpty == true && older?.paidJobs == 3 && older?.totalCents == 7800)
        precondition(local?.isTest == true)

        let invalid = try [
            read(forOtherUser: true), read(currency: "usd"), read(scope: "all"), read(kind: "disabled"),
            read(kind: "unknown"), read(total: -1), read(count: -1), read(count: 0),
            read([paid, paid]), read([job("paid", -2)]), read([job("paid", 1500, "  ")]),
            read([paid], total: 1249), read([paid, job()], total: 2499), read([paid, job()], count: 1),
            read((0..<11).map { _ in job("canceled") })
        ]
        precondition(invalid.allSatisfy { $0 == nil })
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
            return .preview
        }
        let late = Task { await store.bind(old) }
        while suspended == nil { await Task.yield() }
        await store.bind(new)
        suspended?.resume(returning: .unavailable)
        await late.value
        guard case .loaded(.preview) = store.visibleState(for: new),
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
            return .preview
        }
        let identity = PayIdentity(owner: UUID(), role: "guardian")
        await store.bind(identity)
        guard case .failed = store.visibleState(for: identity) else { preconditionFailure("Expected error") }
        async let first: Void = store.refresh()
        async let second: Void = store.refresh()
        _ = await (first, second)
        await store.bind(identity)
        precondition(requests == 2)
        guard case .loaded(.preview) = store.visibleState(for: identity) else { preconditionFailure("Expected retry") }
    }
}
