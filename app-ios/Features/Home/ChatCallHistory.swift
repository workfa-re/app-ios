import Combine
import SwiftUI
import Supabase

nonisolated struct ChatCallEvent: Decodable, Identifiable, Equatable {
    let id: UUID
    let event_type, created_at, kind, state: String
    let outgoing: Bool
    let starts_at: String?
    let duration_seconds: Int?

    static func parse(_ raw: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(raw)) ?? (try? Date(raw, strategy: .iso8601))
    }

    var date: Date? { Self.parse(created_at) }
    var appointment: Date? { starts_at.flatMap(Self.parse) }
    var invitation: Bool { event_type == "invitation" }
}

enum ChatTimelineRow: Identifiable {
    case message(MemberMessage)
    case call(ChatCallEvent)
    var id: UUID {
        switch self { case .message(let value): value.id; case .call(let value): value.id }
    }
    var date: Date? {
        switch self { case .message(let value): value.date; case .call(let value): value.date }
    }
    func own(_ user: UUID) -> Bool {
        switch self { case .message(let value): value.senderID == user; case .call(let value): value.outgoing }
    }
}

@MainActor final class ChatCallHistory: ObservableObject {
    @Published var events: [ChatCallEvent] = []
    @Published var hasOlder = false
    @Published var failed = false
    private var pages = 1
    private var ticket = UUID()

    func refresh(_ thread: UUID, older: Bool = false) async {
        let request = UUID()
        ticket = request
        let count = pages + (older ? 1 : 0)
        var result: [ChatCallEvent] = []
        do {
            for index in 0..<count {
                var params: [String: String] = ["p_thread":thread.uuidString]
                if let before = result.last { params["p_before"] = before.created_at; params["p_before_id"] = before.id.uuidString }
                let page: [ChatCallEvent] = try await JobBridgeSupabaseClient.shared.rpc("chat_call_events",params: params).execute().value
                guard ticket == request, !Task.isCancelled else { return }
                result.append(contentsOf: page)
                if page.count < 40 || index == count-1 {
                    hasOlder = page.count == 40
                    break
                }
            }
            pages = count
            events = result
            failed = false
        } catch { if ticket == request, !Task.isCancelled { failed = true } }
    }
}

struct ChatCallHistoryRow: View {
    let item: ChatCallEvent
    let thread: UUID
    let writable: Bool
    let refresh: () async -> Void
    let dial: (String) -> Void
    @State private var busy = false
    @State private var error: String?

    private var title: String {
        if item.invitation { return item.kind == "video" ? "Geplanter Videoanruf" : "Geplantes Telefonat" }
        return item.kind == "video" ? "Videoanruf" : "Audioanruf"
    }
    private var symbol: String {
        if item.invitation { return "calendar.badge.clock" }
        if item.state == "missed", !item.outgoing { return "phone.down" }
        if item.kind == "video" { return "video" }
        return item.outgoing ? "phone.arrow.up.right" : "phone.arrow.down.left"
    }
    private var detail: String {
        if item.invitation, let at = item.appointment {
            let state = switch item.state {
            case "pending": at > .now ? "Vorgeschlagen" : "Abgelaufen"
            case "accepted": "Zugesagt"
            case "cancelled": "Abgesagt"
            default: "Abgelehnt"
            }
            return at.formatted(date: .abbreviated, time: .shortened) + " · " + state
        }
        var values = [item.outgoing ? "Ausgehend" : "Eingehend"]
        if let date = item.date { values.append(date.formatted(date: .omitted,time: .shortened)) }
        if item.state == "missed" { values.append(item.outgoing ? "Nicht erreicht" : "Verpasst") }
        else if item.state == "declined" { values.append("Abgelehnt") }
        if let seconds = item.duration_seconds { values.append(String(format: "%d:%02d Min.", seconds/60, seconds%60)) }
        return values.joined(separator: " · ")
    }
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 23, height: 23)
                .foregroundStyle(item.state == "missed" && !item.outgoing ? Color.red : JobBridgeTheme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title).font(.subheadline.weight(.semibold))
                Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary)
                if writable {
                    ViewThatFits(in: .horizontal) { HStack(spacing: 14) { actions }; VStack(alignment:.leading) { actions } }
                        .buttonStyle(.borderless).font(.footnote.weight(.semibold)).disabled(busy)
                }
                if let error { Text(verbatim: error).font(.caption).foregroundStyle(.red) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.regularMaterial, in: .rect(cornerRadius: 16)).padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }
    @ViewBuilder private var actions: some View {
        if item.invitation, let at = item.appointment {
            if at > .now, !item.outgoing && item.state == "pending" {
                Button("Zusagen") { respond("accept") }.frame(minHeight: 40)
            }
            if at > .now, ["pending","accepted"].contains(item.state) {
                Button(item.outgoing || item.state == "accepted" ? "Absagen" : "Ablehnen") { respond(item.outgoing ? "cancel" : "decline") }.frame(minHeight: 40)
            }
            if item.state == "accepted" {
                Button("Anrufen") { dial(item.kind) }.frame(minHeight: 40)
            }
        } else {
            Button(item.outgoing ? "Erneut anrufen" : "Zurückrufen") { dial(item.kind) }.frame(minHeight: 40)
        }
    }
    private func respond(_ action: String) {
        guard !busy else { return }
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                try await JobBridgeSupabaseClient.shared.rpc("chat_reply_call",params:["p_thread":thread.uuidString,"p_message":item.id.uuidString,"p_action":action]).execute()
                await refresh()
            } catch { self.error = "Antwort konnte nicht gespeichert werden." }
        }
    }
}

struct ChatPlanCallSheet: View {
    let thread: UUID
    let onSent: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var when = Date.now.addingTimeInterval(3600)
    @State private var kind = "audio"
    @State private var nonce = UUID()
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Datum und Uhrzeit", selection: $when, in: Date.now...Date.now.addingTimeInterval(365*86400))
                Picker("Anrufart", selection: $kind) { Text("Audioanruf").tag("audio"); Text("Videoanruf").tag("video") }
                if let error { Text(verbatim: error).foregroundStyle(.red) }
            }
            .navigationTitle("Telefonat planen")
            .safeAreaInset(edge:.bottom) {
                Button { Task { await send() } } label: { Text(busy ? "Wird gesendet …" : "Einladung senden").frame(maxWidth:.infinity) }
                    .buttonStyle(.glassProminent).controlSize(.large).padding().disabled(busy || when <= .now)
            }
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Abbrechen") { dismiss() }.disabled(busy) } }
            .onChange(of: when) { nonce = UUID() }.onChange(of: kind) { nonce = UUID() }
        }
        .interactiveDismissDisabled(busy)
    }
    private func send() async {
        guard !busy, when > .now else { return }
        busy = true; error = nil; defer { busy = false }
        do {
            try await JobBridgeSupabaseClient.shared.rpc("chat_plan_call",params:["p_thread":thread.uuidString,"p_nonce":nonce.uuidString,
                "p_kind":kind,"p_starts_at":when.ISO8601Format()]).execute()
            await onSent(); dismiss()
        } catch { self.error = "Die Einladung konnte nicht gesendet werden." }
    }
}
