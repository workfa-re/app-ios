import SwiftUI

struct JobBridgePayView: View {
    @EnvironmentObject private var session: JobBridgeSessionStore
    @EnvironmentObject private var pay: PayOverviewStore
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @AppStorage(PayPrivacy.key) private var hidden = false

    private var state: PayOverviewStore.State {
        session.profileUnavailable && session.profile == nil ? .failed : pay.visibleState(for: session.payIdentity)
    }

    var body: some View {
        GeometryReader { window in
            let columns = window.size.width >= (type > .large ? 880 : 744) && type <= .xxLarge
            ScrollView {
                PayPage(state: state, hidden: hidden || phase != .active, columns: columns) {
                    Task { await reload() }
                }
            }
        }
        .background(JobBridgeTheme.canvas)
        .navigationTitle("JobBridge Pay")
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .toolbar {
            if case .loaded(.earnings) = state {
                ToolbarItem(placement: .primaryAction) {
                    PayPrivacyToggle(hidden: $hidden)
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("pay.privacy")
                }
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
}

struct PayPage: View {
    let state: PayOverviewStore.State
    let hidden: Bool
    let columns: Bool
    let retry: () -> Void
    @State private var showCard = false
    @Namespace private var transition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summary: EarningsSummary? {
        guard case .loaded(.earnings(let summary)) = state else { return nil }
        return summary
    }

    var body: some View {
        let split = columns && summary != nil
        let axis = split
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
        axis {
            VStack(alignment: .leading, spacing: 0) {
                preview
                overview
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 24))
            .clipShape(.rect(cornerRadius: 24))
            if let summary {
                EarnedJobs(summary: summary, hidden: hidden)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, split ? 24 : 16)
        .padding(.top, 10).padding(.bottom, 28)
        .frame(maxWidth: split ? 1056 : 620, alignment: .leading)
        .frame(maxWidth: .infinity)
        .sheet(isPresented: $showCard) {
            #if os(iOS)
            if reduceMotion {
                PayCardPreview()
            } else {
                PayCardPreview().navigationTransition(.zoom(sourceID: "card", in: transition))
            }
            #else
            PayCardPreview()
            #endif
        }
    }

    private var preview: some View {
        Button { showCard = true } label: {
            Image("PayCardDetail").resizable().scaledToFit()
                .overlay(alignment: .topTrailing) {
                    Label("Kartenentwurf", systemImage: "info.circle")
                        .font(JobFeedType.font(size: 14, relativeTo: .subheadline, weight: .medium))
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.36), in: .capsule)
                        .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.75) }
                        .padding(14)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Entwurf der JobBridge Karte")
        .accessibilityHint("Zeigt die ganze Karte und die Idee dahinter.")
        .accessibilityIdentifier("pay.cardPreview")
        #if os(iOS)
        .matchedTransitionSource(id: "card", in: transition)
        #endif
    }

    @ViewBuilder private var overview: some View {
        switch state {
        case .loading:
            ProgressView("Verdienst laden").frame(maxWidth: .infinity, minHeight: 74)
        case .loaded(.earnings(let summary)):
            EarningsTotal(summary: summary, hidden: hidden)
        case .loaded(.preview):
            Text("Die Bezahlung vereinbart ihr direkt miteinander.")
                .font(JobFeedType.font(size: 16, relativeTo: .body))
                .fixedSize(horizontal: false, vertical: true)
        case .failed, .loaded(.unavailable):
            VStack(alignment: .leading, spacing: 12) {
                Text("Dein Verdienst ist gerade nicht verfügbar.")
                    .font(JobFeedType.font(size: 16, relativeTo: .body, weight: .medium))
                Button("Erneut versuchen", action: retry)
                    .buttonStyle(.glass)
                    .accessibilityIdentifier("pay.retry")
            }
        }
    }
}

struct PayCardPreview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Image("PayCardFull").resizable().scaledToFit()
                    .clipShape(.rect(cornerRadius: 22))
                    .accessibilityLabel("Dunkelblaue Karte mit silberner JobBridge-Brücke")
                VStack(alignment: .leading, spacing: 12) {
                    Text("Die JobBridge Karte")
                        .font(JobFeedType.font(size: 26, relativeTo: .title, weight: .semibold))
                        .tracking(-0.7)
                        .accessibilityAddTraits(.isHeader)
                    Text("So stellen wir uns eine Bank für junge Leute vor. Mit einem eigenen Konto und einer Karte könntest du deinen Verdienst im Blick behalten und Geld für deine Ziele zurücklegen.")
                        .font(JobFeedType.font(size: 16, relativeTo: .body))
                        .lineSpacing(3)
                    Text("Die Karte ist ein Entwurf. Konto und Karte sind noch nicht verfügbar.")
                        .font(JobFeedType.font(size: 14, relativeTo: .footnote))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6).padding(.top, 20)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 22)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .top) {
            HStack {
                Text("JobBridge Pay").font(.headline)
                Spacer()
                Button("Schließen", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.primary)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
            }
            .padding(.leading, 22).padding(.trailing, 16).padding(.top, 16)
        }
        .presentationDetents(type > .large ? [.large] : [.height(526), .large])
        .presentationDragIndicator(.visible)
    }
}
