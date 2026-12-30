import Foundation

nonisolated struct PayIdentity: Equatable {
    let owner: UUID
    let role: String
}

nonisolated enum PayOverview {
    case earnings(EarningsSummary)
    case preview
    case unavailable
}

nonisolated struct EarningsSummary {
    struct Job: Identifiable {
        let id: UUID
        let title: String
        let date: Date?
        let cents: Int
    }

    let totalCents: Int
    let paidJobs: Int
    let recentJobs: [Job]
    let isTest: Bool

    var jobsLabel: String {
        paidJobs == 1 ? "1 bezahlter Job" : "\(paidJobs) bezahlte Jobs"
    }
}

/// The history is capped at ten changes. Only the server total includes older jobs.
nonisolated struct EarningsResponse: Decodable {
    private struct Totals: Decodable {
        let scope: String
        let confirmedCents: Int
        let paidJobs: Int
    }

    private struct Entry: Decodable {
        let id: UUID
        let state: String
        let title: String
        let startsAt: String?
        let earningsCents: Int

        var jobDate: Date? {
            guard let startsAt else { return nil }
            return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(startsAt))
                ?? (try? Date.ISO8601FormatStyle().parse(startsAt))
        }
    }

    private let ownerId: UUID
    private let kind: String
    private let currency: String
    private let earnings: Totals
    private let recentPayments: [Entry]

    func summary(for owner: UUID) -> EarningsSummary? {
        guard ownerId == owner, ["live", "sandbox", "local"].contains(kind),
              currency == "eur", earnings.scope == "confirmed_workfare_payments",
              earnings.confirmedCents >= 0, earnings.paidJobs >= 0,
              earnings.paidJobs > 0 || earnings.confirmedCents == 0,
              recentPayments.count <= 10,
              Set(recentPayments.map(\.id)).count == recentPayments.count else { return nil }

        var jobs: [EarningsSummary.Job] = []
        var remaining = earnings.confirmedCents
        for entry in recentPayments where entry.state == "paid" {
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 240, jobs.count < earnings.paidJobs,
                  (0...remaining).contains(entry.earningsCents) else { return nil }
            remaining -= entry.earningsCents
            jobs.append(.init(id: entry.id, title: title, date: entry.jobDate, cents: entry.earningsCents))
        }

        return EarningsSummary(totalCents: earnings.confirmedCents, paidJobs: earnings.paidJobs,
                               recentJobs: jobs, isTest: kind != "live")
    }
}
