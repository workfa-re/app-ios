import SwiftUI

struct WorkfarePayView: View {
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var overview: WorkfarePayData.Overview?
    @State private var failed = false
    @State private var showsMorePayments = false
    @State private var latestRequest = UUID()

    private let settingsURL = URL(string: "https://app.workfa.re/app-home/settings/payments")!
    private let methodURL = URL(string: "https://app.workfa.re/app-home/settings/payments#payment-method-title")!
    private let guardianURL = URL(string: "https://app.workfa.re/guardian/access")!
    private let membershipURL = URL(string: "https://app.workfa.re/app-home/settings/membership")!
    private var identity: String {
        let role = session.profile.map { $0.accountType ?? "unknown" } ?? "loading"
        return "\(session.userID?.uuidString ?? "")/\(role)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let overview {
                    switch overview {
                    case let .buyer(settings): buyer(settings)
                    case let .recipient(settings, summary): recipient(settings, summary)
                    case .guardian:
                        VStack(alignment: .leading, spacing: 17) {
                            heroLabel("Familienbereich", environment: .live)
                            Text("Freigaben und Auszahlungen")
                                .font(JobFeedType.font(size: 33, relativeTo: .title, weight: .semibold))
                                .tracking(-1.1)
                            Text("Verwalte die Auszahlungen deiner Kinder.")
                                .font(.body).foregroundStyle(.secondary)
                            heroLink("Familienbereich öffnen", to: guardianURL)
                        }.payStatement()
                    case .unavailable: unavailable
                    }
                } else if failed || session.profileUnavailable {
                    notice("Zahlungsübersicht nicht verfügbar", symbol: "arrow.triangle.2.circlepath",
                           detail: "Deine Zahlungsdaten konnten nicht geladen werden.")
                    Button("Erneut versuchen") {
                        Task {
                            if session.profileUnavailable { await session.loadProfile() }
                            await load()
                        }
                    }.buttonStyle(.glass)
                    webLink("Zahlungsbereich im Web", to: settingsURL)
                } else {
                    ProgressView("Zahlungsübersicht laden").frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(.background)
        .refreshable { await load() }
        .task(id: identity) {
            overview = nil
            showsMorePayments = false
            await load()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
    }

    private func load() async {
        guard let owner = session.userID, let profile = session.profile else { return }
        guard let role = profile.accountType else {
            latestRequest = UUID()
            failed = false
            overview = .unavailable
            return
        }
        let request = UUID()
        latestRequest = request
        failed = false
        do {
            let result = try await WorkfarePayData.overview(owner: owner, role: role)
            guard !Task.isCancelled, request == latestRequest, session.userID == owner, session.profile?.accountType == role else { return }
            overview = result
        } catch {
            guard !Task.isCancelled, request == latestRequest, session.userID == owner, session.profile?.accountType == role else { return }
            overview = nil
            failed = true
        }
    }

    @ViewBuilder private func buyer(_ settings: BuyerPaySettings) -> some View {
        if settings.kind == .disabled { unavailable } else {
            VStack(alignment: .leading, spacing: 18) {
                heroLabel("Zahlungsmittel", environment: settings.kind)
                if settings.buyerReady, let method = settings.method {
                    let isSimulation = method.brand == "simulation"
                    VStack(alignment: .leading, spacing: 6) {
                        Text(isSimulation ? "Test-Zahlungsmittel" : cardBrand(method.brand))
                            .font(JobFeedType.font(size: 25, relativeTo: .title2, weight: .semibold))
                            .tracking(-0.7)
                        if !isSimulation, let digits = method.last4, digits.count == 4,
                           digits.utf8.allSatisfy({ (48...57).contains($0) }) {
                            Text(verbatim: "••••  " + digits)
                                .font(JobFeedType.font(size: 37, relativeTo: .largeTitle, weight: .semibold)).monospacedDigit()
                                .tracking(0.6).lineLimit(1).minimumScaleFactor(0.65)
                                .accessibilityLabel("Karte mit Endziffern " + digits.map(String.init).joined(separator: " "))
                        }
                        if !isSimulation, let month = method.expiryMonth, (1...12).contains(month),
                           let year = method.expiryYear, (2000...9999).contains(year) {
                            Text(verbatim: String(format: "Gültig bis %02d/%04d", month, year))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.privacySensitive()
                } else {
                    Text(settings.buyerReady ? "Zahlungsmittel hinterlegt" : "Kein Zahlungsmittel hinterlegt")
                        .font(.title2.weight(.semibold))
                    if !settings.buyerReady && !settings.featureEnabled && settings.setupEnabled != true {
                        Text("Die Einrichtung ist für dein Konto noch nicht freigeschaltet.")
                            .foregroundStyle(.secondary)
                    }
                }
                if settings.pendingRemoval == true {
                    Label("Entfernung wird verarbeitet", systemImage: "clock").font(.subheadline)
                } else if settings.buyerReady || settings.featureEnabled || settings.setupEnabled == true {
                    heroLink(settings.buyerReady ? "Zahlungsmittel verwalten" : "Zahlungsmittel einrichten", to: methodURL)
                }
            }.payStatement()

            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Zahlungsverwaltung")
                VStack(spacing: 5) {
                    if settings.featureEnabled || settings.setupEnabled == true {
                        webRow("Zahlungen und Belege", symbol: "list.bullet.rectangle", to: settingsURL)
                    }
                    webRow("Gebühren und Abo", symbol: "calendar", to: membershipURL)
                }.payPanel()
            }
        }
    }

    @ViewBuilder private func recipient(_ settings: RecipientPaySettings, _ summary: PayEarningsSummary?) -> some View {
        if settings.kind == .disabled { unavailable } else {
            VStack(alignment: .leading, spacing: 16) {
                heroLabel("Gesamtverdienst", environment: settings.kind)
                if let summary {
                    VStack(alignment: .leading, spacing: 5) {
                        PayAmount(value: summary.earnings.confirmedCents)
                            .accessibilityIdentifier("pay.earnings")
                        Text(summary.earnings.paidJobs == 1 ? "1 bezahlter Job" : "\(summary.earnings.paidJobs) bezahlte Jobs")
                            .font(.subheadline).foregroundStyle(.secondary).privacySensitive()
                    }
                } else {
                    Text("Der Betrag ist gerade nicht abrufbar.").foregroundStyle(.secondary)
                    Button("Aktualisieren") { Task { await load() } }.buttonStyle(.glass)
                }
            }.payStatement()

            Link(destination: settingsURL) {
                HStack(spacing: 12) {
                    Image(systemName: "building.columns")
                        .font(.body.weight(.medium))
                        .frame(width: 39, height: 39)
                        .foregroundStyle(JobBridgeTheme.accent)
                        .background(JobBridgeTheme.accent.opacity(0.09), in: .circle)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Auszahlungen")
                            .font(JobFeedType.font(size: 17, relativeTo: .headline, weight: .semibold))
                        Text(payoutStatus(settings)).font(.subheadline).foregroundStyle(.secondary)
                        if settings.status != "ready", settings.eligibility == "minor_review_required" {
                            Text("Dein Elternteil kann die Einrichtung im Familienbereich prüfen.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if settings.status == "not_started",
                                  settings.canStart == false || (settings.featureEnabled == false && settings.setupEnabled != true) {
                            Text("Die Einrichtung ist für dein Konto noch nicht freigeschaltet.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
                .payPanel()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pay.manage")
            .accessibilityHint("Öffnet Verfügbarkeit und Auszahlungen auf der Website.")

            if let summary {
                if summary.earnings.underReviewCents > 0 || summary.earnings.refundedCents > 0 {
                    VStack(alignment: .leading, spacing: 12) {
                        if summary.earnings.underReviewCents > 0 {
                            metric("In Prüfung", value: money(summary.earnings.underReviewCents))
                        }
                        if summary.earnings.refundedCents > 0 {
                            metric("Erstattet", value: money(summary.earnings.refundedCents))
                        }
                    }.payPanel()
                }
                VStack(alignment: .leading, spacing: 5) {
                    sectionTitle("Letzte Zahlungen")
                    if summary.recentPayments.isEmpty {
                        notice("Noch keine Zahlungen", symbol: "list.bullet.rectangle",
                               detail: "Sobald ein Job über JobBridge Pay abgerechnet wird, erscheint er hier.")
                    } else {
                        let payments = summary.recentPayments
                        VStack(spacing: 0) {
                            ForEach(payments.prefix(showsMorePayments ? payments.count : 3)) { item in
                                PayTransactionRow(payment: item)
                            }
                        }
                        .padding(.top, 3)
                        if payments.count > 3 {
                            Button(showsMorePayments ? "Weniger anzeigen" : "Weitere Zahlungen anzeigen") {
                                showsMorePayments.toggle()
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                        }
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private func metric(_ title: String, value: String) -> some View {
        LabeledContent(title) { Text(verbatim: value).fontWeight(.semibold).foregroundStyle(.primary) }
            .font(.subheadline).monospacedDigit().privacySensitive()
    }

    private func heroLabel(_ title: String, environment: PayEnvironment) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Spacer(minLength: 10)
                testMode(environment)
            }
            VStack(alignment: .leading, spacing: 8) { Text(title); testMode(environment) }
        }
        .font(JobFeedType.font(size: 16, relativeTo: .headline, weight: .medium))
        .foregroundStyle(.primary)
    }

    @ViewBuilder private func testMode(_ environment: PayEnvironment) -> some View {
        if environment == .sandbox || environment == .local {
            PayTestMode()
        }
    }

    private func heroLink(_ title: String, to url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                Text(title).multilineTextAlignment(.leading)
                Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 5).padding(.vertical, 4)
        }
        .buttonStyle(.glass)
        .foregroundStyle(.primary)
        .accessibilityIdentifier("pay.manage")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func webLink(_ title: String, to url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: "arrow.up.right").font(.subheadline.weight(.semibold))
                .padding(.vertical, 4)
        }.buttonStyle(.glass).accessibilityIdentifier("pay.manage")
    }

    private func webRow(_ title: String, symbol: String, to url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24).foregroundStyle(JobBridgeTheme.accent)
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func notice(_ title: String, symbol: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }.payPanel()
    }

    @ViewBuilder private var unavailable: some View {
        notice("Zahlungen noch nicht verfügbar", symbol: "wallet.bifold",
               detail: "Für dein Konto ist derzeit keine Zahlungsübersicht freigeschaltet.")
        webLink("Zahlungsbereich im Web", to: settingsURL)
    }

    private func payoutStatus(_ settings: RecipientPaySettings) -> String {
        switch settings.status {
        case "ready": settings.payoutsEnabled ? "Auszahlungen aktiviert" : "Einrichtung abgeschlossen"
        case "onboarding": "Einrichtung begonnen"
        case "pending": settings.checkedAt == nil ? "Bestätigung ausstehend" : "Angaben werden geprüft"
        case "restricted": (settings.requirementCount ?? 0) > 0 ? "Weitere Angaben erforderlich" : "Auszahlungen eingeschränkt"
        case "not_started": "Noch nicht eingerichtet"
        default: "Status derzeit nicht verfügbar"
        }
    }

    private func cardBrand(_ raw: String?) -> String {
        switch raw?.lowercased() {
        case "visa": "Visa"
        case "mastercard": "Mastercard"
        case "amex": "American Express"
        case "diners": "Diners Club"
        case "jcb": "JCB"
        case "discover": "Discover"
        case "unionpay": "UnionPay"
        default: "Karte"
        }
    }
}

private struct PayAmount: View {
    let value: Int

    var body: some View {
        Text(money(value))
            .font(JobFeedType.font(size: 51, relativeTo: .largeTitle, weight: .semibold)).monospacedDigit()
            .tracking(-1.9).minimumScaleFactor(0.55)
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            .privacySensitive()
    }
}

private extension PayEarningsSummary.Payment {
    var recordedDate: Date? {
        guard let raw = updatedAt else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw))
            ?? (try? Date.ISO8601FormatStyle().parse(raw))
    }
}

private struct PayTransactionRow: View {
    let payment: PayEarningsSummary.Payment
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    private var status: String {
        switch payment.state {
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

    private var amount: String {
        (payment.state == "paid" && payment.earningsCents > 0 ? "+" : "") + money(payment.earningsCents)
    }

    var body: some View {
        let date = payment.recordedDate
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: payment.title).font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: subtitle(for: date)).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: amount)
                .font(.body.weight(.medium)).monospacedDigit()
                .foregroundStyle(payment.state == "paid" ? (scheme == .dark ? Color.mint : Color(red: 0.02, green: 0.37, blue: 0.29)) : Color.primary)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: payment.title))
        .accessibilityValue(Text(verbatim: [status, amount, date?.formatted(date: .complete, time: .omitted)]
            .compactMap { $0 }.joined(separator: ", ")))
        .privacySensitive()
    }

    private func subtitle(for date: Date?) -> String {
        guard let date else { return status }
        let needsYear = !Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        let format = Date.FormatStyle.dateTime.day().month(.abbreviated)
        let day = date.formatted(needsYear ? format.year() : format)
        return payment.state == "paid" ? day : day + " · " + status
    }
}

private func money(_ cents: Int) -> String {
    (Decimal(cents) / 100).formatted(.currency(code: "EUR"))
}

struct PayWordmark: View {
    var body: some View {
        let brand = Text(verbatim: "JobBridge")
            .font(JobFeedType.font(size: 24, relativeTo: .title2, weight: .semibold))
        let pay = Text(verbatim: "Pay")
            .font(JobFeedType.font(size: 24, relativeTo: .title2))
            .foregroundStyle(.white.opacity(0.82))
        Text("\(brand) \(pay)").tracking(-0.9)
    }
}

struct PayTestMode: View {
    var body: some View {
        Text("Testbetrieb")
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(0.82))
            .accessibilityLabel("Testbetrieb mit simulierten Zahlungen")
    }
}

extension View {
    func payStatement(compact: Bool = false) -> some View {
        self.padding(.horizontal, compact ? 20 : 22)
            .padding(.vertical, compact ? 18 : 23)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background(JobBridgeTheme.buttonBlue, in: .rect(cornerRadius: compact ? 20 : 24))
            .environment(\.colorScheme, .dark)
    }
}

private extension View {
    func payPanel() -> some View {
        self.padding(.horizontal, 17).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JobBridgeTheme.canvas, in: .rect(cornerRadius: 19))
    }
}
