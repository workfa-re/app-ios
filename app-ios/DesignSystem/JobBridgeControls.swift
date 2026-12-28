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
