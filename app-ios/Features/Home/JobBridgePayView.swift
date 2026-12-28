import SwiftUI

struct JobBridgePayView: View {
    @EnvironmentObject private var session: JobBridgeSessionStore
    @EnvironmentObject private var pay: PayOverviewStore
    @AppStorage(PayPrivacy.key) private var hidden = false
    @State private var showBreakdown = false
    @Environment(\.scenePhase) private var phase

    private var state: PayOverviewStore.State {
        session.profileUnavailable && session.profile == nil ? .failed : pay.visibleState(for: session.payIdentity)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch state {
                case .loading:
                    ProgressView("Zahlungen laden")
                        .frame(maxWidth: .infinity, minHeight: 180)
                case .failed:
                    ContentUnavailableView {
                        Label("Zahlungen nicht abrufbar", systemImage: "wifi.exclamationmark")
                    } actions: {
                        retry
                    }
                    webRow("Zahlungsbereich im Web", icon: "safari", url: JobBridgeWeb.payments).payPanel()
                case .loaded(let overview):
                    switch overview {
                    case let .recipient(settings, summary):
                        recipient(settings, summary)
                    case .buyer(let settings):
                        buyer(settings)
                    case .guardian:
                        PayCard(state: state, compact: false)
                        webRow("Familienbereich öffnen", icon: "person.2", url: JobBridgeWeb.guardian).payPanel()
                    case .unavailable:
                        ContentUnavailableView("JobBridge Pay", systemImage: "creditcard",
                            description: Text("Die Zahlungsübersicht ist für dein Konto noch nicht freigeschaltet."))
                        webRow("Zahlungsbereich im Web", icon: "safari", url: JobBridgeWeb.payments).payPanel()
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 28)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(JobBridgeTheme.canvas)
        .navigationTitle("JobBridge Pay")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    PayPrivacyToggle(hidden: $hidden)
                    Button { Task { await reload() } } label: {
                        Label("Aktualisieren", systemImage: "arrow.clockwise")
                    }
                    Link(destination: JobBridgeWeb.help) {
                        Label("Hilfe und Kontakt", systemImage: "questionmark.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Zahlungsoptionen")
                .accessibilityIdentifier("pay.options")
            }
        }
        .refreshable { await reload() }
    }

    private func reload() async {
        if session.profile == nil {
            await session.loadProfile()
        } else {
            await pay.refresh()
        }
    }

    private var retry: some View {
        Button("Erneut versuchen") { Task { await reload() } }
            .buttonStyle(.glass)
    }

    @ViewBuilder private func recipient(_ settings: RecipientPaySettings, _ summary: PayEarningsSummary?) -> some View {
        PayCard(state: state, compact: false)
        VStack(spacing: 0) {
            webRow("Auszahlungen", icon: "building.columns", value: settings.payoutLabel, url: JobBridgeWeb.payments)
                .accessibilityIdentifier("pay.manage")
            if let summary {
                let pending = summary.earnings.underReviewCents
                let review = pending > 0 && !hidden && phase == .active
                    ? PayPrivacy.amount(pending, hidden: false) + " in Prüfung" : nil
                Divider().padding(.leading, 38)
                Button { showBreakdown = true } label: {
                    PayRowLabel(title: "Verdienst im Detail", icon: "chart.bar", value: review)
                        .privacySensitive()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pay.breakdown")
                .sheet(isPresented: $showBreakdown) { PayBreakdown() }
            }
        }
        .payPanel()
        if settings.needsParent {
            Text("Für die Einrichtung muss ein Elternteil die Auszahlungen im Familienbereich prüfen.")
                .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 5)
        }

        if let summary {
            PayActivityList(payments: summary.recentPayments)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Verdienst und Zahlungsverlauf konnten gerade nicht geladen werden.")
                    .foregroundStyle(.secondary)
                retry
            }.padding(.horizontal, 5)
        }
    }

    @ViewBuilder private func buyer(_ settings: BuyerPaySettings) -> some View {
        PayCard(state: state, compact: false)
        VStack(spacing: 0) {
            if settings.canManage {
                webRow(settings.buyerReady ? "Zahlungsmittel verwalten" : "Zahlungsmittel einrichten",
                       icon: "creditcard", url: JobBridgeWeb.method)
                    .accessibilityIdentifier("pay.manage")
                Divider().padding(.leading, 38)
            }
            if settings.buyerReady || settings.featureEnabled || settings.setupEnabled == true {
                webRow("Zahlungen und Belege", icon: "doc.text", url: JobBridgeWeb.payments)
                Divider().padding(.leading, 38)
            }
            webRow("Gebühren und Abo", icon: "calendar", url: JobBridgeWeb.membership)
        }
        .payPanel()
    }

    private func webRow(_ title: String, icon: String, value: String? = nil, url: URL) -> some View {
        Link(destination: url) {
            HStack(spacing: 10) {
                PayRowLabel(title: title, icon: icon, value: value)
                Image(systemName: "safari").font(.footnote).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }.contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Öffnet die JobBridge-Website.")
    }
}

private struct PayRowLabel: View {
    let title: String
    let icon: String
    let value: String?

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 25).foregroundStyle(JobBridgeTheme.accent).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { name.fixedSize(); Spacer(minLength: 0); detail.fixedSize() }
                VStack(alignment: .leading, spacing: 5) { name; detail }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 12).frame(minHeight: 58)
        .contentShape(.rect)
    }

    private var name: some View {
        Text(title).font(JobFeedType.font(size: 16, relativeTo: .body, weight: .medium))
    }

    @ViewBuilder private var detail: some View {
        if let value { Text(value).font(.subheadline).foregroundStyle(.secondary) }
    }
}

private struct PayBreakdown: View {
    @EnvironmentObject private var session: JobBridgeSessionStore
    @EnvironmentObject private var pay: PayOverviewStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage(PayPrivacy.key) private var hidden = false

    var body: some View {
        NavigationStack {
            List {
                if case let .loaded(.recipient(settings, summary?)) = pay.visibleState(for: session.payIdentity) {
                    Section {
                        metric("Bestätigt", summary.earnings.confirmedCents)
                        LabeledContent("Bezahlte Jobs", value: String(summary.earnings.paidJobs))
                    } footer: {
                        Text("Die Summe umfasst bestätigte Zahlungen über JobBridge Pay. Die Überweisung auf dein Bankkonto kann später erfolgen.")
                    }
                    Section {
                        metric("In Prüfung", summary.earnings.underReviewCents)
                        metric("Erstattet", summary.earnings.refundedCents)
                    } footer: {
                        Text("Beide Beträge zählen nicht zum bestätigten Verdienst.")
                    }
                    if settings.kind.isTest { Text("Testbetrieb mit simulierten Zahlungen").foregroundStyle(.secondary) }
                } else {
                    Text("Übersicht zurzeit nicht verfügbar.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(JobBridgeTheme.canvas)
            .navigationTitle("Verdienst im Detail")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .presentationBackground(JobBridgeTheme.canvas)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func metric(_ label: String, _ amount: Int) -> some View {
        LabeledContent(label, value: PayPrivacy.amount(amount, hidden: hidden || phase != .active))
            .monospacedDigit().privacySensitive()
    }
}

extension View {
    func payPanel() -> some View {
        padding(.horizontal, 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 20))
    }
}
