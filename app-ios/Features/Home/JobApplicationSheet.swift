import SwiftUI

struct JobApplicationSheet: View {
    let job: MemberJob
    @Binding var message: String
    let submit: (String) async throws -> JobApplicationReadiness
    let finished: (JobApplicationReadiness) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sending = false
    @State private var confirmed = false
    @State private var failure: String?
    @FocusState private var editing: Bool

    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var messageIsValid: Bool { JobApplicationService.isValidMessage(message) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 10) {
                            JobCategoryArt(category: job.jobCategory, size: 38)
                            Text(verbatim: job.title)
                                .font(JobFeedType.font(size: 26, relativeTo: .title2, weight: .semibold))
                                .accessibilityAddTraits(.isHeader)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 16) { summaryFacts }
                            VStack(alignment: .leading, spacing: 5) { summaryFacts }
                        }
                        .font(.subheadline)
                        Text("Du reservierst den Job mit deiner Bewerbung. Den Termin vereinbart ihr im Chat.")
                            .padding(.top, 7)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Deine Nachricht").font(.headline)
                            Text("Optional").font(.footnote).foregroundStyle(.secondary)
                        }
                        TextField("", text: $message, axis: .vertical)
                            .lineLimit(4...9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 15))
                            .overlay {
                                if editing {
                                    RoundedRectangle(cornerRadius: 15).strokeBorder(JobBridgeTheme.accent, lineWidth: 1.5)
                                }
                            }
                            .focused($editing)
                            .disabled(sending)
                            .accessibilityLabel("Nachricht an den Auftraggeber")
                            .accessibilityIdentifier("job.application.message")
                        if trimmed.isEmpty {
                            Text("Ohne eigene Nachricht senden wir „Ich interessiere mich für diesen Job.“")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if !messageIsValid {
                            Text("Deine Nachricht muss zwischen 3 und 1.200 Zeichen lang sein.")
                                .font(.footnote).foregroundStyle(.red)
                        }
                    }
                    if let failure {
                        Text(verbatim: failure).font(.subheadline).foregroundStyle(.red)
                            .accessibilityIdentifier("job.application.error")
                    }
                }
                .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
                .padding(JobBridgeTheme.pageInset)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(JobBridgeTheme.canvas.ignoresSafeArea())
            .jobBridgeNavigationTitle("Bewerbung")
            .toolbar {
                ToolbarItem(placement: cancelPlacement) {
                    Button("Abbrechen") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(sending)
                        .accessibilityIdentifier("job.application.cancel")
                }
            }
            .jobBridgeBottomBar {
                JobReservationSlider(isValid: messageIsValid, sending: sending, confirmed: confirmed) {
                    guard messageIsValid, !sending, !confirmed else { return }
                    failure = nil
                    editing = false
                    sending = true
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .onChange(of: message) { _, _ in failure = nil }
        .task(id: sending) {
            guard sending else { return }
            defer { sending = false }
            do {
                let outcome = try await submit(trimmed)
                guard !Task.isCancelled else { return }
                switch outcome {
                case .ready:
                    failure = "Die Bewerbung wurde noch nicht bestätigt. Bitte versuche es erneut."
                case .existing:
                    confirmed = true
                    AccessibilityNotification.Announcement("Bewerbung bestätigt. Der Job ist für dich reserviert.").post()
                    finished(outcome)
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 400 : 800))
                    if !Task.isCancelled { dismiss() }
                default:
                    finished(outcome)
                    dismiss()
                }
            } catch {
                guard !Task.isCancelled else { return }
                if let connection = error as? URLError {
                    failure = connection.code == .notConnectedToInternet
                        ? "Du bist offline. Sobald du wieder online bist, kannst du die Bewerbung erneut senden."
                        : "Die Verbindung wurde unterbrochen. Versuche es erneut."
                } else {
                    failure = error.localizedDescription
                }
            }
        }
        .onChange(of: failure) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
    }

    @ViewBuilder private var summaryFacts: some View {
        if let amount = job.amount {
            Text(verbatim: amount + " " + job.unit).fontWeight(.semibold).foregroundStyle(JobBridgeTheme.accent)
        }
        if let city = job.location {
            Label(city, systemImage: "mappin").foregroundStyle(.secondary)
        }
    }

    private var cancelPlacement: ToolbarItemPlacement {
        #if os(iOS) || os(visionOS)
        .topBarTrailing
        #else
        .automatic
        #endif
    }
}
