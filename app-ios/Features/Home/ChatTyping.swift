import Combine
import Supabase
import SwiftUI

@MainActor
final class ChatTyping: ObservableObject {
    @Published private(set) var partnerIsTyping = false
    private var send: ((Bool) async -> Void)?
    private var idle: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var lastInput: Date?
    private var lastPulse: Date?
    private var session = UUID()

    func watch(_ conversation: MemberConversation, user: UUID) async {
        let generation = UUID()
        session = generation
        let id = conversation.id.uuidString.lowercased()
        let actor = user.uuidString.lowercased()
        let client = JobBridgeSupabaseClient.shared
        let channel = client.channel((conversation.isDirect ? "direct:" : "activity:") + id) { $0.isPrivate = true }
        let stream = channel.broadcastStream(event: "typing")
        let broadcast: (Bool) async -> Void = { active in
            let payload: JSONObject = [
                "application_id": .string(id), "user_id": .string(actor), "is_typing": .bool(active)
            ]
            if channel.status == .subscribed {
                await channel.broadcast(event: "typing", message: payload)
            } else {
                _ = try? await channel.httpSend(event: "typing", message: payload, timeout: 2)
            }
        }
        send = broadcast

        do {
            await client.realtimeV2.setAuth()
            try await channel.subscribeWithError()
            try Task.checkCancellation()
            guard session == generation else { throw CancellationError() }
            send = broadcast
            if let lastInput, Date().timeIntervalSince(lastInput) < 3 {
                lastPulse = .now
                await broadcast(true)
            }
            for await event in stream {
                guard !Task.isCancelled, session == generation else { break }
                guard let payload = event["payload"]?.objectValue ?? (event["application_id"] == nil ? nil : event),
                      payload["application_id"]?.stringValue == id,
                      let sender = payload["user_id"]?.stringValue, sender.lowercased() != actor,
                      let active = payload["is_typing"]?.boolValue else { continue }
                partnerIsTyping = active
                expiry?.cancel()
                if active {
                    expiry = Task {
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        self.partnerIsTyping = false
                    }
                }
            }
        } catch { /* The composer works independently of presence. */ }
        if session == generation {
            let needsStop = lastPulse != nil
            send = nil
            lastPulse = nil
            lastInput = nil
            idle?.cancel()
            expiry?.cancel()
            partnerIsTyping = false
            if needsStop { await broadcast(false) }
            if session == generation { await client.removeChannel(channel) }
        }
    }

    func changed(_ draft: String) {
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { stop(); return }
        let now = Date()
        lastInput = now
        if let send, now.timeIntervalSince(lastPulse ?? .distantPast) >= 0.7 {
            lastPulse = now
            Task { await send(true) }
        }
        idle?.cancel()
        idle = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self.stop()
        }
    }

    func stop() {
        lastInput = nil
        idle?.cancel()
        guard lastPulse != nil, let send else { return }
        lastPulse = nil
        Task { await send(false) }
    }
}

struct ChatTypingIndicator: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 7) {
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion)) { tick in
                HStack(spacing: 3) {
                    ForEach(0..<3) { index in
                        let phase = (tick.date.timeIntervalSinceReferenceDate - Double(index) * 0.14)
                            .truncatingRemainder(dividingBy: 1.15)
                        Circle().frame(width: 4, height: 4)
                            .offset(y: reduceMotion ? 0 : -2.5 * sin(.pi * min(1, phase / 0.45)))
                    }
                }
            }
            Text(verbatim: "\(name) tippt …").font(.caption).lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + " tippt")
        .accessibilityIdentifier("chat.typing")
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
    }
}
