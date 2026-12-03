import Foundation
import Supabase

nonisolated struct DirectChatAccess: Decodable {
    let can_write: Bool
    let i_block: Bool
}

private nonisolated struct DirectInboxRow: Decodable {
    let thread_id, profile_id: UUID
    let full_name, company_name, avatar_url, preview: String?
    let last_activity: Date
    let unread: Int
    let can_write: Bool

    var conversation: MemberConversation {
        let name = [company_name, full_name].compactMap { $0 }.first { !$0.isEmpty }
        return MemberConversation(id: thread_id, title: "", partner: name, preview: preview, unread: unread,
                                  canWrite: can_write, lastActivity: last_activity, avatarURL: ChatActivityService.avatar(avatar_url),
                                  lastMessageAt: last_activity, partnerID: profile_id, isDirect: true)
    }
}

extension ChatActivityService {
    static func directInbox(offset: Int, limit: Int, matching id: UUID? = nil) async throws -> [MemberConversation] {
        do {
            let query = try client.rpc("chat_direct_inbox")
            if let id { _ = query.eq("thread_id", value: id) }
            let rows: [DirectInboxRow] = try await query
                .order("last_activity", ascending: false).order("thread_id")
                .range(from: offset, to: offset + limit - 1).execute().value
            return rows.map(\.conversation)
        } catch let error as PostgrestError where error.code == "PGRST202" {
            return []
        }
    }

    static func conversation(for contact: ChatSavedContact) async throws -> MemberConversation {
        if let thread = contact.thread, thread.canWrite { return thread }
        let id: UUID = try await client.rpc("chat_open_direct", params: ["p_contact": contact.id]).execute().value
        let access = try await directAccess(id)
        return MemberConversation(id: id, title: "", partner: contact.name, preview: nil, unread: 0,
                                  canWrite: access.can_write, avatarURL: avatar(contact.avatar_url),
                                  partnerID: contact.id, isDirect: true)
    }

    static func person(_ conversation: MemberConversation) async throws -> ChatPerson {
        guard conversation.isDirect else { return try await person(conversation.id) }
        let people: [ChatPerson] = try await client.rpc("chat_direct_profile", params: ["p_thread": conversation.id]).execute().value
        guard let person = people.first else { throw ConversationError(reason: "Kontakt nicht verfügbar.") }
        return person
    }

    static func directAccess(_ id: UUID) async throws -> DirectChatAccess {
        try await client.rpc("chat_direct_access", params: ["p_thread": id]).execute().value
    }

    static func setDirectBlock(_ id: UUID, blocked: Bool) async throws {
        try await client.rpc("chat_direct_block", params: ["p_thread": AnyJSON.string(id.uuidString), "p_block": .bool(blocked)]).execute()
    }
}
