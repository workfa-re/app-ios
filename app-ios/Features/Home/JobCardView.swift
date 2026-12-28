import SwiftUI

struct JobCardView: View {
    let job: MemberJob
    let profile: MemberProfile
    let openJob: () -> Void
    let openProvider: (JobCreator) -> Void

    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric(relativeTo: .headline) private var titleWidth: CGFloat = 128
    @State private var unavailablePhoto: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openJob) {
                VStack(alignment: .leading, spacing: 13) {
                    if type.isAccessibilitySize {
                        HStack(alignment: .top, spacing: 12) { artwork; title }
                        compensation
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 12) {
                                artwork
                                title.frame(minWidth: titleWidth, maxWidth: .infinity, alignment: .leading)
                                compensation
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .top, spacing: 12) { artwork; title }
                                compensation
                            }
                        }
                    }
                    facts
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .accessibilityIdentifier("job." + job.id.uuidString.lowercased())
            .accessibilityHint("Öffnet die Jobdetails.")

            if !profile.isProvider, let creator = job.creator {
                Divider().padding(.horizontal, 16)
                Button { openProvider(creator) } label: {
                    footer {
                        HStack(spacing: 8) {
                            JobProviderAvatar(creator: creator, size: 23)
                            Text(verbatim: creator.name)
                                .font(JobFeedType.font(size: 14, relativeTo: .subheadline, weight: .medium))
                                .lineLimit(type.isAccessibilitySize ? nil : 2)
                        }
                    }
                }
                .accessibilityHint("Öffnet das Profil von " + creator.name)
                .accessibilityIdentifier("job.provider." + job.id.uuidString.lowercased())
            } else if profile.isProvider || job.published != nil {
                Button(action: openJob) {
                    footer {
                        if profile.isProvider {
                            Text([job.offerStatus, job.reachLabel].compactMap { $0 }.joined(separator: " · "))
                                .font(.subheadline.weight(.medium))
                        }
                    }
                }
                .accessibilityHint("Öffnet die Jobdetails.")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
        .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 22))
        .shadow(color: .black.opacity(0.035), radius: 6, y: 2)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: job.title)
                .font(JobFeedType.font(size: 19, relativeTo: .headline, weight: .semibold))
                .tracking(-0.45).lineLimit(type.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            JobCategoryLabel(job: job, showsIcon: false)
        }
    }

    private var hasPhoto: Bool { job.photoURL != nil && job.photoURL != unavailablePhoto }

    @ViewBuilder private var artwork: some View {
        if hasPhoto {
            JobPhotoView(job: job, layout: .card, onUnavailable: { unavailablePhoto = $0 })
                .frame(width: 55, height: 55)
                .background(.quaternary, in: .rect(cornerRadius: 12))
                .overlay(alignment: .bottomTrailing) {
                    JobCategoryArt(category: job.jobCategory, size: 25)
                        .padding(2)
                        .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 9))
                        .offset(x: 5, y: 5)
                        .allowsHitTesting(false)
                }
                .accessibilityHidden(true)
        } else {
            JobCategoryArt(category: job.jobCategory, size: 55)
        }
    }

    @ViewBuilder private var compensation: some View {
        if let amount = job.amount {
            VStack(alignment: type.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                Text(verbatim: amount)
                    .font(JobFeedType.font(size: 19, relativeTo: .headline, weight: .semibold))
                    .tracking(-0.55).monospacedDigit()
                Text(verbatim: job.payment == "fixed" ? "pauschal" : "pro Std.")
                    .font(JobFeedType.font(size: 13, relativeTo: .footnote))
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: !type.isAccessibilitySize, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Vergütung: " + amount + (job.payment == "fixed" ? " pauschal" : " pro Stunde"))
        } else {
            Text("Vergütung offen").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    place.fixedSize()
                    schedule.fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) { place; schedule }
            }
            if !profile.isProvider, job.marketID != profile.marketID,
               let market = job.marketName, market != job.location {
                Text(verbatim: "Aus " + market).font(.footnote)
            }
        }
        .font(JobFeedType.font(size: 14, relativeTo: .subheadline))
        .foregroundStyle(.secondary)
    }

    private var place: some View {
        HStack(spacing: 5) {
            Image(systemName: "mappin").accessibilityHidden(true)
            Text(verbatim: job.locationLine(for: profile))
        }
    }

    private var schedule: some View {
        HStack(spacing: 5) {
            Image(systemName: job.kind == "recurring" ? "repeat" : "calendar").accessibilityHidden(true)
            Text(verbatim: job.kind == "recurring" ? job.rhythm : "Einmalig")
        }
    }

    private func footer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content().fixedSize(); Spacer(minLength: 0); timestamp.fixedSize() }
            VStack(alignment: .leading, spacing: 5) { content(); timestamp }
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .contentShape(.rect)
    }

    @ViewBuilder private var timestamp: some View {
        if let published = job.published {
            Text(published, format: .relative(presentation: .named))
                .font(JobFeedType.font(size: 13, relativeTo: .footnote)).foregroundStyle(.secondary)
        }
    }
}

struct JobCategoryArt: View {
    let category: JobCategory
    let size: CGFloat
    var framed = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(category.asset)
            .renderingMode(.original)
            .resizable().scaledToFit()
            .padding(size * 0.06)
            .frame(width: size, height: size)
            .background(framed || scheme == .dark ? Color(red: 0.93, green: 0.95, blue: 1) : .clear,
                        in: .rect(cornerRadius: size * 0.26))
            .accessibilityHidden(true)
    }
}

struct JobCategoryLabel: View {
    let job: MemberJob
    var onBlue = false
    var showsIcon = true

    var body: some View {
        HStack(spacing: 6) {
            if showsIcon {
                JobCategoryArt(category: job.jobCategory, size: onBlue ? 28 : 23)
            }
            Text(verbatim: job.jobCategory.name)
                .font(JobFeedType.font(size: 13, relativeTo: .footnote, weight: .medium))
                .foregroundStyle(onBlue ? Color.white : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, showsIcon ? 2 : 8)
        .padding(.trailing, showsIcon ? 10 : 8)
        .padding(.vertical, showsIcon ? 2 : 3)
        .background(onBlue ? Color.white.opacity(0.12) : Color.primary.opacity(0.055), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Kategorie: " + job.jobCategory.name)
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
