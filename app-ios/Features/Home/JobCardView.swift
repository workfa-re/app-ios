import SwiftUI

struct JobCardView: View {
    let job: MemberJob
    let profile: MemberProfile
    let openJob: () -> Void
    let openProvider: (JobCreator) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    @State private var unavailablePhoto: URL?

    private var hasPhoto: Bool { job.photoURL != nil && job.photoURL != unavailablePhoto }

    private let surface = RoundedRectangle(cornerRadius: 22, style: .continuous)
    private let inset: CGFloat = 19

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openJob) {
                VStack(alignment: .leading, spacing: 0) {
                    if hasPhoto {
                        HStack(alignment: .center, spacing: 0) {
                            title
                            if !typeSize.isAccessibilitySize { photo }
                        }
                        terms.padding(.top, 9)
                    } else {
                        let topRow = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                        topRow {
                            title
                            compensation.fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                        }
                        JobCategoryLabel(job: job).padding(.top, 8)
                    }
                    facts.padding(.top, 12)
                    if hasPhoto && typeSize.isAccessibilitySize { photo }

                    if profile.isProvider, job.offerStatus != nil || job.reachLabel != nil || job.published != nil {
                        ownerSummary.padding(.top, 14)
                    } else if job.creator == nil, job.published != nil {
                        timestamp.padding(.top, 10)
                    }
                }
                .padding(inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityIdentifier("job." + job.id.uuidString.lowercased())
            .accessibilityHint("Öffnet die Jobdetails.")

            if !profile.isProvider, let creator = job.creator {
                Button { openProvider(creator) } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            providerIdentity(creator).fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 4)
                            timestamp.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            providerIdentity(creator)
                            timestamp
                        }
                    }
                    .padding(.horizontal, inset)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(Color.primary.opacity(scheme == .dark ? 0.045 : 0.025))
                    .contentShape(.rect)
                }
                .accessibilityLabel("Profil von " + creator.name)
                .accessibilityIdentifier("job.provider." + job.id.uuidString.lowercased())
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
        .background(JobBridgeTheme.fieldSurface)
        .clipShape(surface)
        .shadow(color: .black.opacity(scheme == .dark ? 0.10 : 0.045), radius: 10, y: 4)
    }

    private var title: some View {
        Text(verbatim: job.title)
            .font(JobFeedType.font(size: 24, relativeTo: .title2, weight: .semibold))
            .tracking(-0.65)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var terms: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                JobCategoryLabel(job: job).fixedSize()
                Spacer(minLength: 0)
                compensation.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                JobCategoryLabel(job: job)
                compensation
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var compensation: some View {
        if let amount = job.amount {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: amount)
                    .font(JobFeedType.font(size: 23, relativeTo: .title2, weight: .semibold))
                    .tracking(-0.7)
                    .monospacedDigit()
                Text(verbatim: job.unit)
                    .font(JobFeedType.font(size: 13, relativeTo: .footnote))
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Vergütung: " + amount + (job.payment == "fixed" ? " pauschal" : " pro Stunde"))
        } else {
            Text("Vergütung offen")
                .font(JobFeedType.font(size: 14, relativeTo: .subheadline, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    place.fixedSize()
                    schedule.fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    place
                    schedule
                }
            }
            if !profile.isProvider, job.marketID != profile.marketID,
               let market = job.marketName, market != job.location {
                Text(verbatim: "Aus " + market).font(.footnote)
            }
        }
        .foregroundStyle(.secondary)
    }

    private var place: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "mappin").font(.footnote.weight(.medium)).accessibilityHidden(true)
            JobLocationLine(job: job, profile: profile)
                .font(JobFeedType.font(size: 14, relativeTo: .subheadline))
        }
    }

    private var schedule: some View { fact(job.rhythm, symbol: job.kind == "recurring" ? "repeat" : "calendar") }

    private func fact(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol)
                .font(.footnote.weight(.medium))
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(JobFeedType.font(size: 14, relativeTo: .subheadline))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var photo: some View {
        JobPhotoView(job: job, layout: .card, onUnavailable: { unavailablePhoto = $0 }).accessibilityHidden(true)
    }

    private func providerIdentity(_ creator: JobCreator) -> some View {
        HStack(spacing: 7) {
            JobProviderAvatar(creator: creator, size: 23)
            Text(verbatim: creator.name)
                .font(JobFeedType.font(size: 13, relativeTo: .footnote, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            Image(systemName: "chevron.forward")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var timestamp: some View {
        if let published = job.published {
            Text(published, format: .relative(presentation: .named))
                .font(JobFeedType.font(size: 12, relativeTo: .caption))
                .foregroundStyle(.secondary)
        }
    }

    private var ownerSummary: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ownerFields
                Spacer(minLength: 0)
                timestamp.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                ownerFields
                timestamp
            }
        }
        .font(JobFeedType.font(size: 13, relativeTo: .footnote))
    }

    @ViewBuilder private var ownerFields: some View {
        if let status = job.offerStatus { Text(verbatim: status).fontWeight(.semibold) }
        if let reach = job.reachLabel { Text(verbatim: reach).foregroundStyle(.secondary) }
    }
}

struct JobCategoryLabel: View {
    let job: MemberJob
    var onBlue = false
    var body: some View {
        if let category = job.category, !category.isEmpty, category != "other" {
            Text(verbatim: job.artwork.label)
                .font(JobFeedType.font(size: 13, relativeTo: .footnote, weight: .medium))
                .foregroundStyle(onBlue ? Color.white.opacity(0.88) : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(onBlue ? Color.white.opacity(0.10) : Color.primary.opacity(0.055), in: .capsule)
                .accessibilityLabel("Kategorie: " + job.artwork.label)
        }
    }
}

struct JobLocationLine: View {
    let job: MemberJob
    let profile: MemberProfile

    var body: some View {
        if let city = job.location, !profile.isProvider, let distance = job.distance(from: profile) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: city)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: "· " + distance)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: city + ", " + distance + " entfernt"))
        } else {
            Text(verbatim: job.locationLine(for: profile))
        }
    }
}

struct JobProviderAvatar: View {
    let creator: JobCreator?
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(.quaternary)
            Text(creator?.initials ?? "A")
                .font(.system(size: max(11, size * 0.31), weight: .semibold))
            if let url = creator?.photoURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}
