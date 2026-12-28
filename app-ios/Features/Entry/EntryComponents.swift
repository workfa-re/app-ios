import SwiftUI
#if os(iOS)
import SafariServices
#endif

enum EntryStyle {
    static func font(_ size: CGFloat = 17, _ weight: Font.Weight = .regular,
                     relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Inter-Regular", size: size, relativeTo: style).weight(weight)
    }

    #if os(macOS)
    static let background = Color(nsColor: .textBackgroundColor)
    #else
    static let background = Color(uiColor: .systemBackground)
    #endif
    static let hint = Color.primary.opacity(0.61)
    static let border = Color.primary.opacity(0.23)
}

struct EntryBrand: View {
    var size: CGFloat = 44
    var body: some View {
        HStack(spacing: 10) {
            Image("JobBridgeLogo").renderingMode(.template).resizable().scaledToFit()
                .frame(width: size * 0.65)
                .foregroundStyle(JobBridgeTheme.accent)
                .frame(width: size, height: size)
                .glassEffect(.regular, in: .circle)
                .accessibilityHidden(true)
            Text(verbatim: "JobBridge")
                .font(EntryStyle.font(size * 0.53, .bold, relativeTo: .title3))
                .tracking(-0.88)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

struct EntryHeader: View {
    var login = false
    @State private var help = false
    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack {
                EntryBrand()
                Spacer(minLength: 12)
                Button { help = true } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 21, weight: .medium))
                        .frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hilfe und Support")
                .accessibilityIdentifier("onboarding.help")
            }
        }
        .frame(minHeight: 52)
        .padding(.vertical, 4)
        .sheet(isPresented: $help) { EntryHelp(login: login) }
    }
}

struct EntryTitle: View {
    let line: String
    let accent: String
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: -4) {
            Text(line)
            Text(accent).foregroundStyle(JobBridgeTheme.accent)
        }
        .font(EntryStyle.font(size, .bold, relativeTo: .largeTitle))
        .tracking(-size * 0.03)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct EntryButtonLabel: View {
    let title: LocalizedStringKey
    var loading = false
    var body: some View {
        ZStack {
            Text(title)
                .font(EntryStyle.font(17, .semibold)).tracking(-0.4)
                .multilineTextAlignment(.center)
                .opacity(loading ? 0 : 1)
            if loading { ProgressView().controlSize(.small) }
        }.frame(maxWidth: .infinity, minHeight: 32).padding(.vertical, 4)
    }
}

private struct EntryPrimary: ViewModifier {
    @Environment(\.colorScheme) var scheme
    func body(content: Content) -> some View {
        content
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(scheme == .dark ? .white : JobBridgeTheme.accent)
            .foregroundStyle(scheme == .dark ? Color.black : Color.white)
    }
}

extension View {
    func entryPrimary() -> some View { modifier(EntryPrimary()) }
    func entryLink() -> some View {
        buttonStyle(.plain)
            .font(EntryStyle.font(15, .medium, relativeTo: .subheadline))
            .foregroundStyle(JobBridgeTheme.accent)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }
    func entryScreen() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(EntryStyle.background.ignoresSafeArea())
            #if os(iOS) || os(visionOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
    }
}

/// Keep registration, confirmation and recovery on the existing platform.
struct EntryWebLink<Label: View>: View {
    let destination: URL
    @ViewBuilder let label: () -> Label
    #if os(iOS)
    @State private var presented = false
    #endif

    var body: some View {
        #if os(iOS)
        Button { presented = true } label: { label() }
            .sheet(isPresented: $presented) {
                EntryBrowser(destination: destination).ignoresSafeArea()
            }
        #else
        Link(destination: destination, label: label)
        #endif
    }
}

#if os(iOS)
private struct EntryBrowser: UIViewControllerRepresentable {
    let destination: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: destination)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#endif
