import SwiftUI

struct JobBridgeBrandHeading: View {
    let title: String
    var isFeed = false

    var body: some View {
        Menu {
            Link(destination: JobBridgeWeb.help) { Label("Hilfe und Kontakt", systemImage: "questionmark.bubble") }
            Link(destination: JobBridgeWeb.privacy) { Label("Datenschutz", systemImage: "hand.raised") }
            Link(destination: JobBridgeWeb.website) { Label("JobBridge-Website", systemImage: "safari") }
        } label: {
            if isFeed {
                Text(verbatim: title)
                    .font(JobFeedType.font(size: 32, relativeTo: .largeTitle, weight: .bold))
                    .tracking(-0.9)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(JobBridgeTheme.accent)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            } else {
                Text(verbatim: title)
                    .font(.custom("Inter-Regular", size: 23, relativeTo: .title3).weight(.bold))
                    .tracking(-0.75)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 220, alignment: .leading)
                    .foregroundStyle(JobBridgeTheme.accent)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .labelStyle(.titleAndIcon)
        .accessibilityLabel(title)
        .accessibilityHint("Öffnet das JobBridge-Menü.")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("brand.menu")
    }
}

extension View {
    func jobBridgeNavigationTitle(_ title: String) -> some View {
        self.navigationTitle(title)
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    JobBridgeBrandHeading(title: title)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .sharedBackgroundVisibility(.hidden)
            }
            #endif
    }
}

extension View {
    func jobBridgeFeedHeader<Accessory: View>(_ title: String, background: Color = JobBridgeTheme.canvas, @ViewBuilder accessory: @escaping () -> Accessory) -> some View {
        self.safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 12) {
                JobBridgeBrandHeading(title: title, isFeed: true)
                Spacer(minLength: 0)
                accessory()
            }
            .padding(.horizontal, 16)
            .padding(.top, 5)
            .padding(.bottom, 9)
            .background(background.ignoresSafeArea(edges: .top))
        }
        .navigationTitle(title)
        #if os(iOS) || os(visionOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }
}
