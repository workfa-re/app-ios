import SwiftUI

struct JobPayEntry: View {
    @EnvironmentObject private var session: JobBridgeSessionStore
    @EnvironmentObject private var pay: PayOverviewStore
    @AppStorage(PayPrivacy.key) private var hidden = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            PayCard(state: pay.visibleState(for: session.payIdentity), compact: true)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Öffnet deine Zahlungsübersicht.")
        .accessibilityIdentifier("jobs.jobBridgePay")
        .contextMenu { PayPrivacyToggle(hidden: $hidden) }
        .accessibilityAction(named: Text(hidden ? "Beträge anzeigen" : "Beträge verbergen")) {
            hidden.toggle()
        }
    }
}

enum PayPrivacy {
    static let key = "jobbridge.pay.hideAmounts"

    static func amount(_ cents: Int, hidden: Bool, positive: Bool = false) -> String {
        if hidden { return "••••" }
        let formatted = (Decimal(cents) / 100).formatted(.currency(code: "EUR").locale(Locale(identifier: "de_DE")))
        return positive && cents > 0 ? "+" + formatted : formatted
    }
}

struct PayPrivacyToggle: View {
    @Binding var hidden: Bool
    var body: some View {
        Button { hidden.toggle() } label: {
            Label(hidden ? "Beträge anzeigen" : "Beträge verbergen",
                  systemImage: hidden ? "lock.open" : "lock")
        }
    }
}

struct PayCard: View {
    let state: PayOverviewStore.State
    let compact: Bool
    @AppStorage(PayPrivacy.key) private var conceal = false
    @Environment(\.scenePhase) private var phase
    private var hidden: Bool { conceal || phase != .active }

    private var overview: PayOverview? {
        guard case let .loaded(value) = state else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 18 : 22) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    heading.fixedSize()
                    Spacer(minLength: 0)
                    testMode.fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) { heading; testMode }
            }
            content
        }
        .padding(.horizontal, compact ? 20 : 22)
        .padding(.vertical, compact ? 17 : 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background { PayCardArtwork() }
        .clipShape(.rect(cornerRadius: 24))
        .contentShape(.rect(cornerRadius: 24))
        .environment(\.colorScheme, .dark)
    }

    private var heading: some View {
        HStack(spacing: 8) {
            Image("JobBridgeLogo").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 25, height: 18).accessibilityHidden(true)
            Text(verbatim: headingText)
                .font(JobFeedType.font(size: 18, relativeTo: .headline, weight: .semibold))
                .tracking(-0.45)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var headingText: String {
        if compact { return "JobBridge Pay" }
        switch overview {
        case .recipient(_, let summary): return summary == nil ? "JobBridge Pay" : "Bestätigter Verdienst"
        case .buyer(let settings): return settings.buyerReady ? "Zahlungsmittel" : "JobBridge Pay"
        case .guardian: return "Familie"
        default: return "JobBridge Pay"
        }
    }

    @ViewBuilder private var testMode: some View {
        if overview?.environment?.isTest == true {
            Text("Testbetrieb")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.black.opacity(0.25), in: .capsule)
                .accessibilityLabel("Testbetrieb mit simulierten Zahlungen")
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            ProgressView().tint(.white).frame(minHeight: 65).accessibilityLabel("Zahlungen laden")
        case .failed:
            message("Daten nicht abrufbar")
        case .loaded(let overview):
            switch overview {
            case .recipient(let settings, let summary):
                if let earnings = summary?.earnings {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: PayPrivacy.amount(earnings.confirmedCents, hidden: hidden))
                            .font(JobFeedType.font(size: compact ? 37 : 48, relativeTo: .largeTitle, weight: .semibold))
                            .tracking(-1.35).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                            .accessibilityLabel(hidden ? "Betrag verborgen" : PayPrivacy.amount(earnings.confirmedCents, hidden: false))
                            .accessibilityIdentifier("pay.earnings")
                            .privacySensitive()
                        subtitle(compact ? "Bestätigter Verdienst" : earnings.jobsLabel)
                    }
                } else if settings.status == "not_started" || settings.needsParent {
                    message("Auszahlungen", note: settings.payoutLabel)
                } else {
                    message("Verdienst nicht abrufbar")
                }
            case .buyer(let settings):
                if settings.pendingRemoval == true {
                    message("Entfernung läuft")
                } else if settings.buyerReady, let method = settings.method {
                    let number = method.digits.map { hidden ? " ••••" : " •••• " + $0 } ?? ""
                    message(method.name + number, note: compact ? "Zahlungsmittel" :
                        (hidden ? nil : method.expiry.map { "Gültig bis " + $0 })).privacySensitive()
                } else if settings.buyerReady {
                    message("Zahlungsmittel hinterlegt")
                } else {
                    message("Zahlungsmittel", note: settings.canManage ? "Jetzt einrichten" : "Noch nicht freigeschaltet")
                }
            case .guardian:
                message("Familienbereich", note: "Freigaben und Auszahlungen")
            case .unavailable:
                message("Noch nicht verfügbar")
            }
        }
    }

    private func message(_ title: String, note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(JobFeedType.font(size: compact ? 21 : 26, relativeTo: .title2, weight: .semibold))
                .tracking(-0.5).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            if let note { subtitle(note) }
        }
    }

    private func subtitle(_ text: String) -> some View {
        Text(verbatim: text)
            .font(JobFeedType.font(size: 14, relativeTo: .subheadline, weight: .medium))
            .foregroundStyle(.white.opacity(0.93))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Linework echoes the arch and suspended deck of the brand mark. It has no data scale.
private struct PayCardArtwork: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.045, green: 0.155, blue: 0.56),
                                Color(red: 0.075, green: 0.265, blue: 0.79),
                                Color(red: 0.18, green: 0.43, blue: 0.97)],
                       startPoint: .bottomLeading, endPoint: .topTrailing)
            .overlay {
                Canvas { context, size in
                    let w = size.width, h = size.height
                    let ink = GraphicsContext.Shading.linearGradient(
                        Gradient(stops: [
                            .init(color: .clear, location: 0.34),
                            .init(color: .white.opacity(0.13), location: 0.55),
                            .init(color: .white.opacity(0.48), location: 0.77),
                            .init(color: .white.opacity(0.18), location: 1)
                        ]), startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
                    // Each arch has its own vanishing point. Leave the leading text area quiet.
                    for index in 0...23 {
                        let t = CGFloat(index) / 23
                        var arch = Path()
                        arch.move(to: CGPoint(x: w * (0.32 + t * 0.19), y: h * 1.15))
                        arch.addCurve(to: CGPoint(x: w * (1.13 - 0.12 * t), y: h * (0.83 + t * 0.20)),
                                      control1: CGPoint(x: w * (0.57 + 0.03 * t), y: h * (0.1 - 0.37 * t)),
                                      control2: CGPoint(x: w * (0.78 + 0.23 * t), y: h * (-0.46 + 0.75 * t)))
                        context.stroke(arch, with: ink, lineWidth: 0.55)
                    }
                    for index in 0...10 {
                        let t = CGFloat(index) / 10
                        var deck = Path()
                        deck.move(to: CGPoint(x: w * 0.32, y: h * (0.79 + t * 0.15)))
                        deck.addQuadCurve(to: CGPoint(x: w * 1.05, y: h * (0.71 - t * 0.14)),
                                          control: CGPoint(x: w * 0.75, y: h * 0.60))
                        context.stroke(deck, with: ink, lineWidth: 0.5)
                    }
                    var ties = context
                    ties.opacity = 0.4
                    for (x, y) in [(0.605, 0.42), (0.686, 0.29), (0.77, 0.27), (0.858, 0.32), (0.937, 0.46)] {
                        var tie = Path()
                        tie.move(to: CGPoint(x: w * x, y: h * y))
                        tie.addLine(to: CGPoint(x: w * x, y: h * 0.65))
                        ties.stroke(tie, with: ink, lineWidth: 0.85)
                    }
                }
            }
            .accessibilityHidden(true)
    }
}
