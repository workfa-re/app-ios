import SwiftUI

struct JobProviderProfileView: View {
    let creator: JobCreator


    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 14) {
                    ProfileIdentityHeading(name: creator.name, role: creator.company_name?.isEmpty == false ? "Unternehmen" : "Jobanbieter", city: location.isEmpty ? nil : location) { size in
                        ProfilePortraitButton(url: creator.photoURL, name: creator.name) {
                            JobProviderAvatar(creator: creator, size: size)
                        }
                    }
                    if let contact = creator.full_name?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !contact.isEmpty, contact != creator.name {
                        Text(verbatim: contact).font(.subheadline)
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
                        Text(creator.company_name?.isEmpty == false ? "Über das Unternehmen" : "Über mich").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text(verbatim: bio).font(.body).lineSpacing(3).textSelection(.enabled)
                    }
                }

                if let providerID = creator.creator_id {
                    JobProviderOffersSection(providerID: providerID)
                }

                if let joined = creator.created_at {
                    Label {
                        Text("Mitglied seit \(joined, format: .dateTime.month(.wide).year().locale(Locale(identifier: "de_DE")))")
                    } icon: { Image(systemName: "calendar") }
                    .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(JobBridgeTheme.pageInset)
            .frame(maxWidth: JobBridgeTheme.columnWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(JobBridgeTheme.canvas.ignoresSafeArea())
        .jobBridgeNavigationTitle("Anbieterprofil")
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
