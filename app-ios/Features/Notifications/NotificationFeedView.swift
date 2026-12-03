#if os(iOS)
import SwiftUI
import Supabase

private nonisolated struct MemberNotice: Decodable, Identifiable {
    let id: UUID
    let title: String
    let body: String?
    let created_at: Date
    let read_at: Date?

    static let fields = "id,title,body,created_at,read_at"
}

struct NotificationDetailView: View {
    let owner: UUID
    let id: UUID
    var showsDone = true
    @Environment(\.dismiss) private var dismiss
    @State private var notice: MemberNotice?
    @State private var failed = false

    var body: some View {
        Group {
            if let notice {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(notice.created_at, format: .dateTime.day().month(.wide).year().hour().minute())
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(verbatim: notice.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        if let body = notice.body, !body.isEmpty { Text(verbatim: body) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding()
                }
            } else if failed {
                ContentUnavailableView {
                    Label("Mitteilung nicht verfügbar", systemImage: "bell")
                } actions: { Button("Erneut laden") { Task { await load() } } }
            } else { ProgressView() }
        }
        .navigationTitle("Mitteilung").navigationBarTitleDisplayMode(.inline)
        .toolbar { if showsDone { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } } }
        .task(id: id) { await load() }
    }

    private func load() async {
        let client = JobBridgeSupabaseClient.shared
        guard client.auth.currentSession?.user.id == owner else { failed = true; return }
        do {
            let rows: [MemberNotice] = try await client.from("notifications").select(MemberNotice.fields)
                .eq("user_id", value: owner).eq("id", value: id).eq("in_app_visible", value: true).limit(1).execute().value
            guard !Task.isCancelled, client.auth.currentSession?.user.id == owner else { return }
            notice = rows.first
            failed = rows.isEmpty
            if let notice, notice.read_at == nil {
                _ = try? await client.rpc("mark_notification_read", params: ["p_notification_id": id]).execute()
            }
        } catch { if !Task.isCancelled { failed = true } }
    }
}

struct NotificationListView: View {
    let owner: UUID
    @State private var notices: [MemberNotice]?
    @State private var failed = false

    var body: some View {
        List {
            if let notices, !notices.isEmpty {
                ForEach(notices) { notice in
                    NavigationLink {
                        NotificationDetailView(owner: owner, id: notice.id, showsDone: false)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: notice.title).font(.body.weight(notice.read_at == nil ? .semibold : .regular))
                            Text(notice.created_at, format: .relative(presentation: .named)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if !failed {
                if notices == nil { ProgressView() }
                else { ContentUnavailableView("Keine Mitteilungen", systemImage: "bell") }
            }
            if failed { Button("Mitteilungen erneut laden") { Task { await load() } } }
        }
        .navigationTitle("Letzte Mitteilungen")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        let client = JobBridgeSupabaseClient.shared
        guard client.auth.currentSession?.user.id == owner else { return }
        do {
            let rows: [MemberNotice] = try await client.from("notifications").select(MemberNotice.fields)
                .eq("user_id", value: owner).eq("in_app_visible", value: true)
                .order("created_at", ascending: false).order("id").limit(50).execute().value
            guard !Task.isCancelled, client.auth.currentSession?.user.id == owner else { return }
            notices = rows
            failed = false
        } catch { if !Task.isCancelled { failed = true } }
    }
}
#endif
