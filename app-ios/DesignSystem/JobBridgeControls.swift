import SwiftUI

struct JobBridgePageTitle: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(JobBridgeTypography.title)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct JobBridgeButtonLabel: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(JobBridgeTypography.label)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 27)
    }
}

extension View {
    func jobBridgeBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            bar()
                .frame(maxWidth: JobBridgeTheme.columnWidth)
                .padding(.horizontal, JobBridgeTheme.pageInset)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
        }
    }

    func jobBridgePrimaryAction() -> some View {
        buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(JobBridgeTheme.buttonBlue)
    }

    func jobBridgeSecondaryAction() -> some View {
        buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
    }
}

enum JobBridgeWeb {
    static let website = URL(string: "https://workfa.re")!
    static let registration = URL(string: "https://app.workfa.re/?authMode=signup")!
    static let passwordRecovery = URL(string: "https://app.workfa.re/auth/forgot-password")!
    static let help = URL(string: "https://workfa.re/kontakt")!
    static let privacy = URL(string: "https://app.workfa.re/legal/datenschutz")!
}
