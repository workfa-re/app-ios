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

    private var callTitle: String {
        if item.kind == "video" { return missedIncoming ? "Verpasster Videoanruf" : "Videoanruf" }
        return missedIncoming ? "Verpasster Sprachanruf" : "Sprachanruf"
    }

    private var missedIncoming: Bool { item.state == "missed" && !item.outgoing }

    private var callDetail: String {
        let direction: String
        switch item.state {
        case "missed" where item.outgoing: direction = "Nicht erreicht"
        case "declined": direction = "Abgelehnt"
        default: direction = item.outgoing ? "Ausgehend" : "Eingehend"
        }
        var values = [direction]
        if let date = item.date { values.append(date.formatted(date: .omitted, time: .shortened)) }
        if let seconds = item.duration_seconds {
            values.append(seconds < 60 ? "\(seconds) Sek." : String(format: "%d:%02d Min.", seconds / 60, seconds % 60))
        }
        return values.joined(separator: " · ")
    }

    private var bubbleShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: item.outgoing ? 16 : 5,
                               bottomTrailingRadius: item.outgoing ? 5 : 16, topTrailingRadius: 16)
    }

    var body: some View {
        Group {
            if item.invitation {
                invitationBody
            } else if writable {
                Button { dial(item.kind) } label: { callBody }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: callTitle + ", " + callDetail))
                    .accessibilityHint(item.outgoing ? "Erneut anrufen." : "Zurückrufen.")
                    .accessibilityIdentifier("chat.history.callback")
            } else {
                callBody.accessibilityElement(children: .combine)
            }
        }
        .padding(item.outgoing ? .leading : .trailing, 28)
        .frame(maxWidth: .infinity, alignment: item.outgoing ? .trailing : .leading)
    }

    private var callBody: some View {
        HStack(spacing: 10) {
            Image(systemName: item.outgoing ? "arrow.up.right" : "arrow.down.left")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(missedIncoming ? Color.red : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: callTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(verbatim: callDetail).font(.caption).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            if writable {
                Image(systemName: item.kind == "video" ? "video.fill" : "phone.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(JobBridgeTheme.accent)
                    .padding(.leading, 3)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .frame(minHeight: 44)
        .background(item.outgoing ? JobBridgeTheme.accent.opacity(0.08) : JobBridgeTheme.fieldSurface, in: bubbleShape)
        .contentShape(bubbleShape)
    }

    private var invitationBody: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(item.kind == "video" ? "Geplanter Videoanruf" : "Geplantes Telefonat",
                  systemImage: "calendar.badge.clock").font(.subheadline.weight(.semibold))
            if let at = item.appointment {
                let state = switch item.state {
                case "pending": at > .now ? "Vorgeschlagen" : "Abgelaufen"
                case "accepted": "Zugesagt"
                case "cancelled": "Abgesagt"
                default: "Abgelehnt"
                }
                Text(verbatim: at.formatted(date: .abbreviated, time: .shortened) + " · " + state)
                    .font(.footnote).foregroundStyle(.secondary)
                if writable {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { invitationActions(at: at) }
                        VStack(alignment: .leading) { invitationActions(at: at) }
                    }
                    .buttonStyle(.borderless).font(.footnote.weight(.semibold)).disabled(busy)
                }
            }
            if let error { Text(verbatim: error).font(.caption).foregroundStyle(.red) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(JobBridgeTheme.fieldSurface, in: bubbleShape)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func invitationActions(at: Date) -> some View {
        if at > .now, !item.outgoing && item.state == "pending" {
            Button("Zusagen") { respond("accept") }.frame(minHeight: 44)
        }
        if at > .now, ["pending", "accepted"].contains(item.state) {
            Button(item.outgoing || item.state == "accepted" ? "Absagen" : "Ablehnen") {
                respond(item.outgoing ? "cancel" : "decline")
            }.frame(minHeight: 44)
        }
        if item.state == "accepted" {
            Button("Anrufen") { dial(item.kind) }.frame(minHeight: 44)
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
