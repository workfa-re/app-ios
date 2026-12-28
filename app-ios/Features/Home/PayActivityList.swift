import SwiftUI

private typealias Payment = PayEarningsSummary.Payment

private extension PayEarningsSummary.Payment {
    var symbol: String {
        switch state {
        case "paid": "checkmark.circle.fill"
        case "canceled": "minus.circle.fill"
        case "refunded": "arrow.uturn.backward.circle.fill"
        case "failed": "exclamationmark.triangle.fill"
        case "review_required": "clock.fill"
        default: "ellipsis.circle.fill"
        }
    }

    var explanation: String {
        switch state {
        case "paid": "Die Zahlung ist bestätigt und zählt zu deinem Verdienst. Die Gutschrift auf deinem Bankkonto kann später erfolgen."
        case "review_required": "Diese Zahlung wird geprüft. Bis zur Klärung zählt der Betrag nicht zu deinem bestätigten Verdienst."
        case "canceled": "Diese Zahlung wurde storniert. Der Betrag zählt nicht zu deinem Verdienst."
        case "refunded": "Der Betrag wurde erstattet und zählt nicht mehr zu deinem Verdienst."
        case "refund_pending": "Die Erstattung wird bearbeitet. Der Betrag ist derzeit nicht im bestätigten Verdienst enthalten."
        case "cancel_pending": "Die Stornierung wird bearbeitet. Der endgültige Status steht noch aus."
        case "failed": "Die Zahlung ist fehlgeschlagen. Der Betrag wurde nicht als Verdienst bestätigt."
        case "authorized": "Der Betrag wurde für den Job reserviert. Die Zahlung ist noch nicht abgeschlossen."
        case "awaiting_confirmation": "Die Bestätigung für diese Zahlung steht noch aus."
        case "ready", "authorization_pending", "capture_pending": "Die Zahlung ist noch nicht abgeschlossen. Sie zählt erst nach Bestätigung zu deinem Verdienst."
        default: "Der genaue Zahlungsstatus ist aktuell nicht verfügbar. Aktualisiere die Übersicht oder melde die Zahlung."
        }
    }

    func tint(in scheme: ColorScheme) -> Color {
        switch state {
        case "paid": scheme == .dark ? .mint : Color(red: 0.015, green: 0.49, blue: 0.33)
        case "failed": .red
        case "review_required", "refund_pending": scheme == .dark ? .orange : Color(red: 0.81, green: 0.40, blue: 0.03)
        case "canceled", "cancel_pending": .secondary
        default: JobBridgeTheme.accent
        }
    }

    var summaryLine: String {
        guard let date = recordedDate else { return status }
        let format = Date.FormatStyle.dateTime.day().month(.abbreviated)
        let day = date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) ? format : format.year())
        return day + " · " + status
    }
}

private struct PaymentMark: View {
    let payment: Payment
    var size: CGFloat = 40
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = payment.tint(in: scheme)
        Image(systemName: "creditcard.fill")
            .font(.system(size: size * 0.47, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(scheme == .dark ? 0.19 : 0.10), in: .rect(cornerRadius: size * 0.33))
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: payment.symbol)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, color)
                    .background(color, in: .circle)
                    .padding(1.6)
                    .background(JobBridgeTheme.fieldSurface, in: .circle)
                    .offset(x: size * 0.07, y: size * 0.07)
            }
            .accessibilityHidden(true)
    }
}

struct PayActivityList: View {
    let payments: [PayEarningsSummary.Payment]
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @AppStorage(PayPrivacy.key) private var hidden = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Letzte Zahlungen")
                .font(JobFeedType.font(size: 22, relativeTo: .title2, weight: .semibold))
                .tracking(-0.55).accessibilityAddTraits(.isHeader)
            if payments.isEmpty {
                Text("Sobald ein Job über JobBridge Pay abgerechnet wird, siehst du die Zahlung hier.")
                    .foregroundStyle(.secondary).padding(.vertical, 16).payPanel()
            } else {
                VStack(spacing: 0) {
                    ForEach(payments) { item in
                        if item.id != payments.first?.id { Divider().padding(.leading, 50) }
                        NavigationLink(value: MemberDestination.payment(item.id)) {
                            row(item)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pay.transaction." + item.id.uuidString.lowercased())
                    }
                }
                .payPanel()
                if payments.count == 10 {
                    Text("Die zehn zuletzt aktualisierten Zahlungen.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
            }
        }
        .padding(.top, 6)
    }

    private func row(_ item: Payment) -> some View {
        let amount = PayPrivacy.amount(item.earningsCents, hidden: hidden || phase != .active, positive: item.state == "paid")
        return HStack(spacing: 12) {
            PaymentMark(payment: item)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    paymentTitle(item).fixedSize()
                    Spacer(minLength: 0)
                    value(amount).fixedSize()
                }
                VStack(alignment: .leading, spacing: 5) { paymentTitle(item); value(amount) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 15)
        .contentShape(.rect)
        .privacySensitive()
        .accessibilityElement(children: .combine)
    }

    private func paymentTitle(_ item: Payment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: item.title).font(JobFeedType.font(size: 16, relativeTo: .body, weight: .medium))
                .lineLimit(type.isAccessibilitySize ? nil : 2)
            Text(verbatim: item.summaryLine).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func value(_ amount: String) -> some View {
        Text(verbatim: amount)
            .font(JobFeedType.font(size: 16, relativeTo: .body, weight: .semibold))
            .monospacedDigit()
    }
}

struct PayPaymentDetail: View {
    let paymentID: UUID
    let openChat: (MemberConversation) -> Void
    @EnvironmentObject private var session: JobBridgeSessionStore
    @EnvironmentObject private var pay: PayOverviewStore
    @Environment(\.scenePhase) private var phase
    @AppStorage(PayPrivacy.key) private var hidden = false
    @Environment(\.colorScheme) private var scheme
    @State private var copying = false
    @State private var opening = false
    @State private var chatError: String?

    private var state: PayOverviewStore.State { pay.visibleState(for: session.payIdentity) }

    private var payment: Payment? {
        guard case let .loaded(.recipient(_, summary?)) = state else { return nil }
        return summary.recentPayments.first { $0.id == paymentID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let item = payment {
                    VStack(spacing: 9) {
                        PaymentMark(payment: item, size: 62).padding(.bottom, 5)
                        if case let .loaded(overview) = state, overview.environment?.isTest == true {
                            Text("Testbetrieb").font(.subheadline.weight(.semibold))
                                .foregroundStyle(JobBridgeTheme.accent)
                        }
                        Text(verbatim: item.title)
                            .font(JobFeedType.font(size: 21, relativeTo: .title2, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(verbatim: PayPrivacy.amount(item.earningsCents, hidden: hidden || phase != .active,
                                                        positive: item.state == "paid"))
                            .font(JobFeedType.font(size: 41, relativeTo: .largeTitle, weight: .semibold))
                            .monospacedDigit().tracking(-1.3).lineLimit(1).minimumScaleFactor(0.5)
                            .privacySensitive()
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 8)

                    VStack(alignment: .leading, spacing: 8) {
                        Label(item.status, systemImage: item.symbol)
                            .font(.headline).foregroundStyle(item.tint(in: scheme))
                        Text(item.explanation).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 16).payPanel()

                    VStack(spacing: 0) {
                        if let date = item.appointment { dateLine("Jobtermin", date); Divider() }
                        if let date = item.recordedDate { dateLine("Aktualisiert", date); Divider() }
                        Button { copying = true } label: {
                            LabeledContent("Zahlungs-ID") {
                                HStack(spacing: 8) {
                                    Text(verbatim: String(item.id.uuidString.prefix(8))).monospaced()
                                    Image(systemName: "doc.on.doc").foregroundStyle(JobBridgeTheme.accent)
                                }
                            }.padding(.vertical, 14).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Zeigt die vollständige Zahlungs-ID zum Kopieren.")
                        .sheet(isPresented: $copying) {
                            VStack(spacing: 20) {
                                Text("Zahlungs-ID").font(.headline)
                                Text(verbatim: item.id.uuidString).font(.body.monospaced())
                                    .textSelection(.enabled).multilineTextAlignment(.center)
                                Button("Fertig") { copying = false }.buttonStyle(.glass)
                            }.padding(24).presentationDetents([.medium])
                        }
                    }.font(.subheadline).payPanel()
                    VStack(spacing: 12) {
                        if item.applicationId != nil {
                            Button { opening = true } label: {
                                Label(opening ? "Öffnen …" : "Chat zum Job", systemImage: "bubble.left")
                                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34)
                            }
                            .jobBridgePrimaryAction().disabled(opening)
                            .accessibilityIdentifier("pay.chat")
                        }
                        if let identity = session.payIdentity {
                            PaymentReportAction(payment: item, identity: identity)
                                .id(item.id)
                        }
                    }
                } else if case .loading = state {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 180)
                } else {
                    ContentUnavailableView("Zahlung nicht verfügbar", systemImage: "doc.text",
                            description: Text("Die Zahlung ist in der aktuellen Übersicht nicht enthalten."))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
        }
        .background(JobBridgeTheme.canvas)
        .navigationTitle("Zahlung")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .task(id: opening) {
            guard opening else { return }
            defer { opening = false }
            guard let identity = session.payIdentity, let applicationID = payment?.applicationId else { return }
            do {
                let rows = try await JobBridgeMemberData().conversations(offset: 0, matching: applicationID)
                guard !Task.isCancelled, session.payIdentity == identity, payment?.applicationId == applicationID else { return }
                if let target = rows.first(where: { $0.id == applicationID && !$0.isDirect }) {
                    openChat(target)
                } else {
                    chatError = "Das Gespräch ist für dein Konto nicht mehr verfügbar."
                }
            } catch {
                if !Task.isCancelled, session.payIdentity == identity {
                    chatError = "Prüfe deine Verbindung und versuche es erneut."
                }
            }
        }
        .alert("Chat konnte nicht geöffnet werden", isPresented: Binding(
            get: { chatError != nil }, set: { if !$0 { chatError = nil } }
        )) {
            Button("OK") {}
        } message: { Text(chatError ?? "") }
    }

    private func dateLine(_ title: String, _ date: Date) -> some View {
        LabeledContent(title) { Text(date.formatted(date: .abbreviated, time: .shortened)) }
            .padding(.vertical, 15)
    }
}
