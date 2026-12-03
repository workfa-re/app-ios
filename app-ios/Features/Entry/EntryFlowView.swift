import SwiftUI

struct EntryFlowView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var displaySize: CGFloat = 43

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let wide = proxy.size.width >= 720 && proxy.size.width > proxy.size.height && !typeSize.isAccessibilitySize

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        JobBridgeBrandHeading(title: "JobBridge")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if wide {
                            HStack(alignment: .center, spacing: 36) {
                                VStack(alignment: .leading, spacing: 20) {
                                    headline
                                    actions
                                }
                                portrait(aspectRatio: 1.14)
                            }
                            .padding(.top, 12)
                            .frame(maxHeight: .infinity)
                        } else {
                            headline
                                .padding(.top, 27)
                            portrait(aspectRatio: 1.04)
                                .padding(.top, 22)
                            Spacer(minLength: 30)
                            actions
                        }
                    }
                    .frame(maxWidth: wide ? 940 : JobBridgeTheme.columnWidth)
                    .padding(.horizontal, JobBridgeTheme.pageInset)
                    .padding(.top, 10)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(JobBridgeTheme.canvas.ignoresSafeArea())
            .navigationTitle("JobBridge")
            #if os(iOS) || os(visionOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
    }

    private var headline: some View {
        Text("FINDE JOBS\nIN DEINER NÄHE.")
            .font(.system(size: displaySize, weight: .bold))
            .tracking(-displaySize * 0.035)
            .lineHeight(.exact(points: displaySize * 1.02))
            .foregroundStyle(JobBridgeTheme.accent)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            .minimumScaleFactor(0.72)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Finde Jobs in deiner Nähe.")
            .accessibilityAddTraits(.isHeader)
    }

    private func portrait(aspectRatio: CGFloat) -> some View {
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                Image("NeighborhoodPortrait")
                    .resizable()
                    .scaledToFill()
            }
            .clipShape(PortraitShape())
            .accessibilityHidden(true)
    }

    private var actions: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 12) {
                NavigationLink {
                    LoginView()
                } label: {
                    JobBridgeButtonLabel(title: "Einloggen")
                        .frame(minHeight: 40)
                }
                .jobBridgePrimaryAction()
                .accessibilityIdentifier("welcome.login")

                Link(destination: JobBridgeWeb.registration) {
                    JobBridgeButtonLabel(title: "Konto erstellen")
                        .frame(minHeight: 40)
                        .foregroundStyle(.primary)
                }
                .jobBridgeSecondaryAction()
                .accessibilityHint("Öffnet die Kontoerstellung im Browser.")
                .accessibilityIdentifier("welcome.register")
            }
        }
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
