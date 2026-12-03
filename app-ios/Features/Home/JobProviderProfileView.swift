import SwiftUI

struct JobProviderProfileView: View {
    let creator: JobCreator

    @ScaledMetric(relativeTo: .title) private var nameSize: CGFloat = 30

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 14) {
                    ProfilePortraitButton(url: creator.photoURL, name: creator.name) {
                        JobProviderAvatar(creator: creator, size: 74)
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Auftraggeber").font(.subheadline).foregroundStyle(.secondary)
                        Text(verbatim: creator.name)
                            .font(.custom("Inter-Regular", size: nameSize).weight(.bold))
                            .tracking(-0.7).accessibilityAddTraits(.isHeader)
                        if let contact = creator.full_name?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !contact.isEmpty, contact != creator.name {
                            Text(verbatim: contact).font(.body)
                        }
                    }
                    if creator.is_staff == true {
                        Label("JobBridge-Team", systemImage: "checkmark.seal.fill").foregroundStyle(JobBridgeTheme.accent)
                    }
                    if creator.provider_verification_status == "verified" {
                        Label("Adresse geprüft", systemImage: "checkmark.shield").foregroundStyle(.primary)
                    }
                }
                .font(.subheadline)

                if let bio = creator.bio?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Über mich").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text(verbatim: bio).font(.body).lineSpacing(3).textSelection(.enabled)
                    }
                }

                if let providerID = creator.creator_id {
                    JobProviderOffersSection(providerID: providerID)
                }

                if !location.isEmpty || creator.created_at != nil {
                    VStack(alignment: .leading, spacing: 13) {
                        if !location.isEmpty {
                            Label(location, systemImage: "mappin.and.ellipse")
                                .accessibilityLabel("Ort: " + location)
                        }
                        if let joined = creator.created_at {
                            Label {
                                Text("Dabei seit \(joined, format: .dateTime.month(.wide).year().locale(Locale(identifier: "de_DE")))")
                            } icon: { Image(systemName: "calendar") }
                        }
                    }
                    .font(.subheadline).labelStyle(.titleAndIcon)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                    .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 18))
                }


                ProfileReviewsDisclosure()
            }
            .padding(JobBridgeTheme.pageInset)
            .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(JobBridgeTheme.canvas.ignoresSafeArea())
        .jobBridgeNavigationTitle("Anbieterprofil")
        #if os(iOS) || os(visionOS)
        .toolbarVisibility(.hidden, for: .tabBar)
        #endif
    }

    private var location: String {
        let country = creator.country?.trimmingCharacters(in: .whitespacesAndNewlines)
        let countryName = country.flatMap {
            $0.count == 2 ? Locale(identifier: "de_DE").localizedString(forRegionCode: $0.uppercased()) ?? $0 : $0
        }
        return [creator.city, countryName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
