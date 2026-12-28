import SwiftUI

struct JobProviderOffersSection: View {
    let providerID: UUID

    @EnvironmentObject private var session: JobBridgeSessionStore
    @State private var jobs: [MemberJob] = []
    @State private var nextOffset = 0
    @State private var hasMore = false
    @State private var loading = true
    @State private var failed = false
    @State private var page = 0
    @State private var retry = 0

    private struct Request: Equatable {
        let provider: UUID
        let viewer: UUID
        let profile: MemberProfile
        let page: Int
        let retry: Int
    }

    var body: some View {
        if let userID = session.userID, let profile = session.profile,
           profile.accountType == "job_seeker" || userID == providerID {
            VStack(alignment: .leading, spacing: 12) {
                Text("Aktuelle Jobs")
                    .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(jobs) { job in
                    NavigationLink {
                        JobDetailView(job: job, profile: profile) { _ in
                            jobs.removeAll { $0.id == job.id }
                            nextOffset = max(0, nextOffset - 1)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            JobCategoryArt(category: job.jobCategory, size: 42)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: job.title).font(.headline).foregroundStyle(.primary)
                                let facts = [job.amount.map { "\($0) \(job.unit)" }, job.location].compactMap { $0 }
                                if !facts.isEmpty {
                                    Text(verbatim: facts.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary).accessibilityHidden(true)
                        }
                        .multilineTextAlignment(.leading).padding(16).contentShape(Rectangle())
                        .background(JobBridgeTheme.fieldSurface, in: .rect(cornerRadius: 16))
                    }.buttonStyle(.plain)
                }
                if loading {
                    ProgressView().accessibilityLabel("Jobs werden geladen")
                } else if failed {
                    Button("Jobs erneut laden") { retry += 1 }
                } else if jobs.isEmpty {
                    Text("Derzeit keine offenen Angebote.").font(.subheadline).foregroundStyle(.secondary)
                } else if hasMore {
                    Button("Weitere Jobs") { page += 1 }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: Request(provider: providerID, viewer: userID, profile: profile, page: page, retry: retry)) {
                if page == 0 { nextOffset = 0; jobs = [] }
                loading = true
                failed = false
                do {
                    let result = try await JobBridgeMemberData().jobs(for: userID, profile: profile,
                                                                      offset: nextOffset, providerID: providerID)
                    try Task.checkCancellation()
                    let known = Set(jobs.map(\.id))
                    jobs += result.filter { !known.contains($0.id) }
                    nextOffset += result.count
                    hasMore = result.count == JobBridgeMemberData.pageSize
                } catch {
                    guard !Task.isCancelled else { return }
                    failed = true
                }
                loading = false
            }
        }
    }
}
