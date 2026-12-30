import SwiftUI

struct JobPayEntry: View {
    @EnvironmentObject private var session: JobBridgeSessionStore
    @EnvironmentObject private var pay: PayOverviewStore
    @AppStorage(PayPrivacy.key) private var hidden = false
    @Environment(\.scenePhase) private var phase
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            PayCard(state: pay.visibleState(for: session.payIdentity), hidden: hidden || phase != .active)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Öffnet JobBridge Pay.")
        .accessibilityIdentifier("jobs.jobBridgePay")
        .contextMenu {
            if session.payIdentity?.role == "job_seeker" {
                PayPrivacyToggle(hidden: $hidden)
            }
        }
        .accessibilityActions {
            if session.payIdentity?.role == "job_seeker" {
                PayPrivacyToggle(hidden: $hidden)
            }
        }
    }
}

enum PayPrivacy {
    static let key = "jobbridge.pay.hideAmounts"

    static func amount(_ cents: Int, hidden: Bool) -> String {
        if hidden { return "••••" }
        return (Decimal(cents) / 100).formatted(.currency(code: "EUR").locale(Locale(identifier: "de_DE")))
    }
}

struct PayPrivacyToggle: View {
    @Binding var hidden: Bool

    var body: some View {
        Button { hidden.toggle() } label: {
            Label(hidden ? "Beträge anzeigen" : "Beträge verbergen",
                  systemImage: hidden ? "eye" : "eye.slash")
        }
    }
}

struct PayCard: View {
    let state: PayOverviewStore.State
    let hidden: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image("JobBridgeLogo").renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 25, height: 18).accessibilityHidden(true)
                Text("JobBridge Pay")
                    .font(JobFeedType.font(size: 18, relativeTo: .headline, weight: .semibold))
                    .tracking(-0.45)
            }
            switch state {
            case .loading:
                ProgressView().tint(.white).frame(minHeight: 65).accessibilityLabel("Verdienst laden")
            case .loaded(.earnings(let summary)):
                EarningsTotal(summary: summary, hidden: hidden, compact: true)
            case .loaded(.preview):
                message("Die JobBridge Karte entdecken")
            case .failed, .loaded(.unavailable):
                message("Verdienst gerade nicht verfügbar")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(JobBridgeTheme.buttonBlue)
        .clipShape(.rect(cornerRadius: 24))
        .contentShape(.rect(cornerRadius: 24))
        .environment(\.colorScheme, .dark)
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text)
            .font(JobFeedType.font(size: 20, relativeTo: .title3, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct EarningsTotal: View {
    let summary: EarningsSummary
    let hidden: Bool
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            Text(summary.isTest ? "Gesamtverdienst (Testdaten)" : "Gesamtverdienst")
                .font(JobFeedType.font(size: compact ? 14 : 16, relativeTo: .subheadline, weight: .medium))
                .opacity(compact ? 0.94 : 0.77)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    amount.fixedSize()
                    Spacer(minLength: 0)
                    count.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    amount
                    count
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var amount: some View {
        let value = PayPrivacy.amount(summary.totalCents, hidden: hidden)
        return Text(verbatim: value)
            .font(JobFeedType.font(size: compact ? 36 : 41, relativeTo: .largeTitle, weight: .semibold))
            .tracking(-1.3).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
            .accessibilityLabel(hidden ? "Betrag verborgen" : value)
            .accessibilityIdentifier("pay.earnings")
            .privacySensitive()
    }

    private var count: some View {
        Text(verbatim: summary.jobsLabel)
            .font(JobFeedType.font(size: 14, relativeTo: .subheadline, weight: .medium))
            .opacity(compact ? 0.94 : 0.74)
            .fixedSize(horizontal: false, vertical: true)
    }
}
