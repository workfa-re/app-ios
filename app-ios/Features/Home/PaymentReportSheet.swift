import SwiftUI

struct PaymentReportAction: View {
    let payment: PayEarningsSummary.Payment
    let identity: PayIdentity
    @EnvironmentObject private var session: JobBridgeSessionStore
    @Environment(\.scenePhase) private var phase
    @State private var presenting = false
    @State private var receipt: PaymentReceipt?
    @State private var generation = UUID()

    var body: some View {
        VStack(spacing: 8) {
            if let receipt, receipt.status == .open {
                Label("Meldung eingegangen", systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(JobBridgeTheme.accent)
                Text("Das JobBridge-Team hat deine Meldung erhalten.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let id = receipt.reportId { ReportReference(id: id) }
            } else {
                if receipt?.status == .closed {
                    Text("Deine letzte Meldung ist abgeschlossen.").font(.footnote).foregroundStyle(.secondary)
                }
                Button { presenting = true } label: {
                    Label("Zahlung melden", systemImage: "flag")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .jobBridgeSecondaryAction()
                .accessibilityIdentifier("pay.report")
            }
        }
        .multilineTextAlignment(.center)
        .sheet(isPresented: $presenting) {
            PaymentReportSheet(payment: payment, identity: identity) { confirmation in
                generation = UUID()
                receipt = confirmation
            }
        }
        .task(id: phase) {
            guard phase == .active, !presenting else { return }
            let ticket = generation
            guard let result = try? await PaymentReports.receipt(for: payment.id, identity: identity),
                  !Task.isCancelled, session.payIdentity == identity, ticket == generation else { return }
            receipt = result
        }
    }
}

private struct PaymentReportSheet: View {
    let payment: PayEarningsSummary.Payment
    let identity: PayIdentity
    let onReceipt: (PaymentReceipt) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: JobBridgeSessionStore
    @State private var draft = PaymentReportDraft()
    @State private var sending = false
    @State private var failure: String?
    @State private var confirmation: PaymentReceipt?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Group {
                if let confirmation {
                    success(confirmation)
                } else {
                    form
                }
            }
            .background(JobBridgeTheme.canvas)
            .navigationTitle("Zahlung melden")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if confirmation == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Abbrechen").disabled(sending)
                    }
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .presentationBackground(JobBridgeTheme.canvas)
        .presentationDragIndicator(.visible)
        .task(id: sending) {
            guard sending else { return }
            await send()
        }
        .onChange(of: session.payIdentity) { _, current in
            if current != identity { dismiss() }
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: payment.title)
                        .font(JobFeedType.font(size: 23, relativeTo: .title2, weight: .semibold))
                    Text(payment.status).foregroundStyle(.secondary)
                }
                Text("Was ist passiert?").font(.headline)
                VStack(spacing: 0) {
                    ForEach(PaymentIssue.allCases, id: \.self) { issue in
                        if issue != PaymentIssue.allCases.first { Divider() }
                        Button {
                            editing = false
                            draft.issue = issue
                            failure = nil
                        } label: {
                            HStack {
                                Text(issue.title)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Image(systemName: draft.issue == issue ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(draft.issue == issue ? JobBridgeTheme.accent : Color.secondary.opacity(0.35))
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 8).frame(minHeight: 50).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(draft.issue == issue ? .isSelected : [])
                    }
                }.payPanel()
                TextField(draft.issue == .other ? "Bitte beschreibe dein Anliegen" : "Beschreibung (optional)",
                          text: $draft.text, axis: .vertical)
                    .focused($editing)
                    .textFieldStyle(.plain)
                    .lineLimit(3...7)
                    .padding(.vertical, 14)
                    .payPanel()
                    .onChange(of: draft.text) { _, value in
                        if value.unicodeScalars.count > PaymentReportDraft.limit {
                            draft.text = String(value.unicodeScalars.prefix(PaymentReportDraft.limit))
                        }
                        failure = nil
                    }
                    .privacySensitive()
                Text("Das JobBridge-Team erhält deine Angaben und die zugehörigen Zahlungsdaten. Die Meldung ändert den Zahlungsstatus nicht. Bitte keine Bank- oder Kartendaten eingeben.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(18).frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .disabled(sending)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if let failure {
                    Text(failure).font(.subheadline).foregroundStyle(.red)
                        .accessibilityIdentifier("pay.report.error")
                }
                Button {
                    guard draft.isValid, !sending else { return }
                    editing = false
                    failure = nil
                    sending = true
                } label: { EntryButtonLabel(title: "Meldung senden", loading: sending) }
                .jobBridgePrimaryAction()
                .disabled(!draft.isValid || sending)
                .accessibilityIdentifier("pay.report.send")
            }
            .frame(maxWidth: JobBridgeTheme.columnWidth).padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(JobBridgeTheme.canvas.ignoresSafeArea(edges: .bottom))
        }
    }

    private func success(_ result: PaymentReceipt) -> some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 54)).foregroundStyle(JobBridgeTheme.accent).accessibilityHidden(true)
                Text(result.status == .closed ? "Meldung abgeschlossen" :
                        (result.created == true ? "Meldung eingegangen" : "Bereits gemeldet"))
                    .font(.title2.bold())
                Text(result.status == .closed ? "Das Team hat diese Meldung bereits bearbeitet." :
                    "Deine Meldung zur Zahlung liegt dem JobBridge-Team vor.")
                    .foregroundStyle(.secondary)
                if let id = result.reportId { ReportReference(id: id) }
                Button { dismiss() } label: { EntryButtonLabel(title: "Fertig") }.jobBridgePrimaryAction()
            }
            .multilineTextAlignment(.center)
            .padding(24).frame(maxWidth: JobBridgeTheme.columnWidth).frame(maxWidth: .infinity).padding(.top, 55)
        }
    }

    private func send() async {
        defer { sending = false }
        guard session.payIdentity == identity else { dismiss(); return }
        do {
            let result = try await PaymentReports.receipt(for: payment.id, identity: identity, submitting: draft)
            guard !Task.isCancelled, session.payIdentity == identity else { return }
            confirmation = result
            onReceipt(result)
        } catch {
            guard !Task.isCancelled, session.payIdentity == identity else { return }
            switch error {
            case PaymentReports.Failure.invalid: failure = "Prüfe den Grund und deine Beschreibung."
            case PaymentReports.Failure.rejected: failure = "Diese Zahlung ist für dein Konto nicht verfügbar."
            case PaymentReports.Failure.unavailable: failure = "Der Meldedienst ist gerade nicht verfügbar. Versuche es später erneut."
            default: failure = "Eingang nicht bestätigt. Prüfe deine Verbindung und versuche es erneut."
            }
        }
    }
}

private struct ReportReference: View {
    let id: UUID
    var body: some View {
        Text("Vorgang \(id.uuidString.prefix(8))")
            .font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
    }
}
