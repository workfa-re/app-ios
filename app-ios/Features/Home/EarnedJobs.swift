import SwiftUI

struct EarnedJobs: View {
    let summary: EarningsSummary
    let hidden: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !summary.recentJobs.isEmpty {
                Text("Letzte bezahlte Jobs")
                    .font(JobFeedType.font(size: 21, relativeTo: .title2, weight: .semibold))
                    .tracking(-0.45)
                    .padding(.leading, 5)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(summary.recentJobs) { job in
                        if job.id != summary.recentJobs.first?.id { Divider() }
                        EarnedJobRow(job: job, hidden: hidden)
                    }
                }
                .padding(.horizontal, 18)
                .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 22))
            }
            Text(note)
                .font(JobFeedType.font(size: 14, relativeTo: .footnote))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
        }
    }

    private var note: String {
        if summary.paidJobs == 0 { return "Die Bezahlung vereinbart ihr direkt miteinander." }
        return "Die Bezahlung vereinbart ihr direkt. Barzahlungen werden hier noch nicht erfasst."
    }
}

private struct EarnedJobRow: View {
    let job: EarningsSummary.Job
    let hidden: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                details
                Spacer(minLength: 0)
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                details
                amount
            }
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: job.title)
                .font(JobFeedType.font(size: 16, relativeTo: .body, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
            if let date = job.date {
                Text(date, format: .dateTime.day().month(.wide).year().locale(Locale(identifier: "de_DE")))
                    .font(JobFeedType.font(size: 14, relativeTo: .subheadline))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var amount: some View {
        let value = PayPrivacy.amount(job.cents, hidden: hidden)
        return Text(verbatim: value)
            .font(JobFeedType.font(size: 17, relativeTo: .headline, weight: .semibold))
            .monospacedDigit()
            .accessibilityLabel(hidden ? "Betrag verborgen" : value)
            .privacySensitive()
    }
}
