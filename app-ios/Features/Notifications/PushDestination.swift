import Foundation

nonisolated struct PushDestination: Equatable, Identifiable {
    enum Target: Equatable {
        case chat(id: UUID, direct: Bool)
        case notification(id: UUID)
    }

    let id: UUID
    let recipient: UUID
    let target: Target

    func isAuthorized(currentUser: UUID?, sessionExpired: Bool) -> Bool {
        currentUser == recipient && !sessionExpired
    }

    init?(_ payload: [AnyHashable: Any]) {
        guard let recipient = (payload["recipient"] as? String).flatMap(UUID.init(uuidString:)),
              let id = (payload["notification_id"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
        self.id = id
        self.recipient = recipient
        if payload["conversation_id"] != nil || payload["conversation_kind"] != nil {
            guard let conversation = (payload["conversation_id"] as? String).flatMap(UUID.init(uuidString:)),
                  let kind = payload["conversation_kind"] as? String, ["direct", "job"].contains(kind) else { return nil }
            target = .chat(id: conversation, direct: kind == "direct")
        } else {
            target = .notification(id: id)
        }
    }
}
