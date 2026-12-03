import SwiftUI

struct JobPayEntry: View {
    let owner: UUID
    let open: () -> Void
    private struct Snapshot {
        let owner: UUID
        let environment: PayEnvironment
        let confirmed: Int?
    }
    @State private var snapshot: Snapshot?

    var body: some View {
        VStack(spacing: 0) {
            if let snapshot, snapshot.owner == owner {
                Button(action: open) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 15) {
                            identity(snapshot.environment).fixedSize()
                            Spacer(minLength: 0)
                            balance(snapshot, alignment: .trailing).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            identity(snapshot.environment)
                            balance(snapshot, alignment: .leading)
                        }
                    }
                    .payStatement(compact: true)
                    .contentShape(.rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Öffnet deine Zahlungsübersicht.")
                .accessibilityIdentifier("jobs.workfarePay")
                .padding(.bottom, 21)
            }
        }
        .task(id: owner) {
            let overview = try? await WorkfarePayData.overview(owner: owner, role: "job_seeker")
            guard !Task.isCancelled else { return }
            if case let .recipient(settings, summary) = overview, settings.kind != .disabled {
                snapshot = Snapshot(owner: owner, environment: settings.kind, confirmed: summary?.earnings.confirmedCents)
            } else {
                snapshot = nil
            }
        }
    }

    private func identity(_ environment: PayEnvironment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PayWordmark()
            if environment == .sandbox || environment == .local { PayTestMode() }
        }
    }

    private func balance(_ snapshot: Snapshot, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            if let cents = snapshot.confirmed {
                Text(Decimal(cents) / 100, format: .currency(code: "EUR"))
                    .font(JobFeedType.font(size: 32, relativeTo: .largeTitle, weight: .semibold))
                    .monospacedDigit()
                    .privacySensitive()
                Text("Gesamtverdienst").font(.footnote)
                    .foregroundStyle(.white.opacity(0.86))
            } else {
                Text("Verdienst nicht verfügbar").font(.subheadline)
            }
        }
    }
}
