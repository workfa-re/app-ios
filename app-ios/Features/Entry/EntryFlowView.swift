import SwiftUI

struct EntryFlowView: View {
    @Environment(\.dynamicTypeSize) private var type
    @State private var restart = false
    @State private var login = false
    var requiresLogin = false

    var body: some View {
        NavigationStack {
            if requiresLogin && !restart {
                LoginView(onUseAnotherAccount: { restart = true })
            } else {
                welcome
            }
        }
        .tint(JobBridgeTheme.accent)
        .sheet(isPresented: $login) {
            LoginView()
                .presentationDragIndicator(.visible)
                .presentationDetents([.large])
        }
    }

    private var welcome: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 680 && proxy.size.width > proxy.size.height && !type.isAccessibilitySize
            let compact = proxy.size.height < 715 || type > .large || proxy.size.width < 375
            let inset: CGFloat = proxy.size.width < 375 ? 17 : 23
            VStack(spacing: 0) {
                EntryHeader()
                ScrollView {
                    if wide {
                        HStack(spacing: 32) {
                            VStack(alignment: .leading, spacing: 22) {
                                title(compact)
                                actions
                            }
                            portrait(height: min(440, max(215, proxy.size.height - 98)))
                        }.padding(.vertical, 12)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            title(compact)
                                .padding(.top, compact ? 18 : 32)
                            let availableWidth = min(536, proxy.size.width) - 2 * inset
                            portrait(height: min(400, availableWidth * 0.84, proxy.size.height * (compact ? 0.37 : 0.445)))
                                .padding(.top, compact ? 18 : 24)
                        }
                        .padding(.bottom, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(compact ? .top : UnitPoint(x: 0.5, y: 0.35), for: .alignment)
                if !wide { actions.padding(.vertical, 12) }
            }
            .padding(.horizontal, inset)
            .frame(maxWidth: wide ? 940 : 536)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }.entryScreen()
    }

    private func title(_ compact: Bool) -> some View {
        EntryTitle(line: "Finde Jobs", accent: "in deiner Nähe.", size: compact ? 37 : 44)
    }

    private func portrait(height: CGFloat) -> some View {
        Color.clear.frame(height: height)
            .overlay {
                Image("NeighborhoodPortrait").resizable().scaledToFill()
            }
            .clipShape(PortraitShape())
            .accessibilityHidden(true)
    }

    private var actions: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 13) {
                Button { login = true } label: { EntryButtonLabel(title: "Einloggen") }
                    .entryPrimary()
                    .accessibilityIdentifier("welcome.login")

                EntryWebLink(destination: JobBridgeWeb.registration) {
                    EntryButtonLabel(title: "Konto erstellen")
                        .foregroundStyle(.primary)
                }
                .jobBridgeSecondaryAction()
                .accessibilityHint("Öffnet die Kontoerstellung auf der JobBridge-Website.")
                .accessibilityIdentifier("welcome.register")
            }
        }
    }
}

struct SessionStatusView: View {
    let needsRetry: Bool
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if needsRetry {
                EntryHeader()
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(JobBridgeTheme.accent)
                            .accessibilityHidden(true)
                        Text("Anmeldung prüfen")
                            .font(EntryStyle.font(32, .bold, relativeTo: .largeTitle))
                            .tracking(-0.9)
                        Text("Wir konnten deine Sitzung gerade nicht prüfen. Überprüfe deine Verbindung und versuche es erneut.")
                            .foregroundStyle(.secondary)
                        Button(action: retry) { EntryButtonLabel(title: "Erneut versuchen") }
                            .entryPrimary()
                    }.padding(.top, 56)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                VStack(spacing: 24) {
                    EntryBrand(size: 58)
                    ProgressView().accessibilityLabel("Anmeldung wird geprüft")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: JobBridgeTheme.columnWidth)
        .padding(.horizontal, 23)
        .entryScreen()
    }
}

private struct PortraitShape: Shape {
    func path(in rect: CGRect) -> Path {
        let span = min(rect.width, rect.height)
        let arch = span * 0.33
        let diagonal = span * 0.23
        let corner = span * 0.035

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + arch, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: corner)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - diagonal))
        path.addLine(to: CGPoint(x: rect.maxX - diagonal, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY),
                    tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: corner)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY),
                    tangent2End: CGPoint(x: rect.minX + arch, y: rect.minY), radius: arch)
        path.closeSubpath()
        return path
    }
}
