import SwiftUI

struct EntryHelp: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    @State private var legal: Bool

    let login: Bool

    init(login: Bool = false, showLegal: Bool = false) {
        self.login = login
        _legal = State(initialValue: showLegal)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if legal {
                        group {
                            EntryWebLink(destination: JobBridgeWeb.imprint) {
                                row("Impressum", icon: "doc.text")
                            }
                            .accessibilityIdentifier("help.imprint")
                            separator
                            EntryWebLink(destination: JobBridgeWeb.privacy) {
                                row("Datenschutz", icon: "hand.raised")
                            }
                            .accessibilityIdentifier("help.privacy")
                        }
                    } else {
                        group(login ? "Anmeldung und Support" : "Kontakt") {
                            if login {
                                EntryWebLink(destination: JobBridgeWeb.passwordRecovery) {
                                    row("Passwort vergessen?", icon: "key")
                                }
                                .accessibilityIdentifier("help.recovery")
                                separator
                            }
                            Button {
                                openURL(JobBridgeWeb.support) { accepted in
                                    if !accepted { openURL(JobBridgeWeb.help) }
                                }
                            } label: {
                                row("Support kontaktieren", icon: "envelope")
                            }
                            .accessibilityHint("Öffnet deine E-Mail-App oder die Kontaktseite.")
                            .accessibilityIdentifier("help.contact")
                        }
                        group("Über JobBridge") {
                            EntryWebLink(destination: JobBridgeWeb.howItWorks) {
                                row("So funktioniert JobBridge", icon: "info.circle")
                            }
                            .accessibilityIdentifier("help.howItWorks")
                            separator
                            Button { legal = true } label: {
                                row("Rechtliches", icon: "book.closed")
                            }
                            .accessibilityIdentifier("help.legal")
                        }
                    }
                }
                .id(legal)
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
                .buttonStyle(.plain)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(sheetHeight), .large])
        .presentationBackground(.regularMaterial)
        .presentationDragIndicator(.visible)
    }

    private var sheetHeight: CGFloat {
        let height: CGFloat = legal ? 208 : login ? 414 : 356
        return height * max(1, scale)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(legal ? "Rechtliches" : "Hilfe")
                .font(EntryStyle.font(24, .bold, relativeTo: .title2))
                .tracking(-0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                if legal { legal = false }
                else { dismiss() }
            } label: {
                if legal {
                    Text("Zurück").font(.body.weight(.medium))
                } else {
                    Image(systemName: "xmark").frame(width: 24, height: 24)
                }
            }
            .buttonStyle(.glass)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(legal ? "Zurück zur Hilfe" : "Schließen")
        }
        .padding(.horizontal, 22)
        .padding(.top, 21)
        .padding(.bottom, 13)
    }

    private func group<Content: View>(_ title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(EntryStyle.font(14, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0, content: content)
                .background(EntryStyle.background.opacity(0.85), in: .rect(cornerRadius: 20))
        }
    }

    private var separator: some View {
        Divider().padding(.leading, 52)
    }

    private func row(_ title: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(JobBridgeTheme.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .font(EntryStyle.font(16, .medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 58)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
