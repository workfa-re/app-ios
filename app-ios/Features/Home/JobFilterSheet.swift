import SwiftUI

struct JobFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var draft: JobFilters
    private let apply: (JobFilters) -> Void

    init(filters: JobFilters, apply: @escaping (JobFilters) -> Void) {
        _draft = State(initialValue: filters)
        self.apply = apply
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        section("Kategorie")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                                 count: type.isAccessibilitySize ? 1 : (type > .large ? 2 : 3)),
                                  spacing: 8) {
                            ForEach(JobCategory.allCases, id: \.self) { choice($0) }
                        }
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        section("Häufigkeit")
                        Picker("Häufigkeit", selection: $draft.frequency) {
                            Text("Alle").tag(nil as JobFilters.Frequency?)
                            ForEach(JobFilters.Frequency.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                        }.filterPicker(large: type.isAccessibilitySize)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        section("Vergütung")
                        Picker("Vergütung", selection: $draft.pricing) {
                            Text("Alle").tag(nil as JobFilters.Pricing?)
                            ForEach(JobFilters.Pricing.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                        }.filterPicker(large: type.isAccessibilitySize)
                    }
                }
                .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(JobBridgeTheme.canvas)
            .navigationTitle("Jobs filtern")
            #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Abbrechen")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Zurücksetzen") { draft = JobFilters() }
                        .disabled(draft == JobFilters())
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    apply(draft)
                    dismiss()
                } label: { EntryButtonLabel(title: "Jobs anzeigen") }
                .jobBridgePrimaryAction()
                .accessibilityIdentifier("jobs.filters.apply")
                .frame(maxWidth: JobBridgeTheme.columnWidth)
                .padding(.horizontal, 18).padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(JobBridgeTheme.canvas.ignoresSafeArea(edges: .bottom))
            }
        }
        .presentationDetents(type > .large ? [.large] : [.height(650), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(JobBridgeTheme.canvas)
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(JobFeedType.font(size: 17, relativeTo: .headline, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func choice(_ category: JobCategory) -> some View {
        let selected = draft.category == category
        return Button {
            draft.category = selected ? nil : category
        } label: {
            VStack(spacing: 3) {
                JobCategoryArt(category: category, size: 38, framed: false)
                Text(category.shortName)
                    .font(JobFeedType.font(size: 14, relativeTo: .subheadline, weight: .medium))
                    .minimumScaleFactor(0.86)
            }
            .padding(.horizontal, 3).padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 76)
            .foregroundStyle(selected ? JobBridgeTheme.accent : Color.primary)
            .background(selected ? JobBridgeTheme.accent.opacity(0.11) : JobBridgeTheme.fieldSurface,
                        in: .rect(cornerRadius: 16))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 16).strokeBorder(JobBridgeTheme.accent, lineWidth: 1.5) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.name)
        .accessibilityHint(selected ? "Erneut tippen, um alle Kategorien anzuzeigen." : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("jobs.category." + category.rawValue)
    }
}

private extension JobCategory {
    var shortName: String {
        switch self {
        case .garden: "Garten"
        case .household: "Haushalt"
        case .pets: "Haustiere"
        case .moving: "Umzug"
        case .shopping: "Einkauf"
        default: name
        }
    }
}

private extension View {
    @ViewBuilder func filterPicker(large: Bool) -> some View {
        if large { pickerStyle(.menu).labelsHidden().frame(minHeight: 44) }
        else { pickerStyle(.segmented).labelsHidden() }
    }
}
