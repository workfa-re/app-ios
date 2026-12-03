import Foundation
import Supabase

nonisolated struct ChatPerson: Decodable {
    let profile_id: UUID
    let full_name: String?
    let company_name: String?
    let account_type: String?
    let bio, city, country, skills, interests: String?
    let avatar_url: String?
    var name: String { [company_name, full_name].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? "Kontakt" }
    var role: String { account_type == "job_provider" ? "Auftraggeber" : "Jobsuchend" }
}

nonisolated struct ChatSavedContact: Decodable, Identifiable {
    let profile_id: UUID
    let full_name, company_name, avatar_url: String?
    let application_id: UUID?
    let can_write: Bool
    var id: UUID { profile_id }
    var name: String { [company_name, full_name].compactMap { $0 }.first { !$0.isEmpty } ?? "Kontakt" }
    var identity: MemberConversation {
        MemberConversation(id: application_id ?? id, title: "", partner: name, preview: nil, unread: 0,
                           canWrite: can_write, avatarURL: ChatActivityService.avatar(avatar_url), partnerID: id)
    }
    var thread: MemberConversation? {
        application_id == nil ? nil : identity
    }
}

nonisolated struct ChatActivity: Decodable {
    struct Job: Decodable {
        let id, posted_by: UUID
        let title: String
        let description, public_location_label, payment_type, job_kind: String?
        let wage_hourly: Decimal?
    }
    struct Appointment: Decodable, Identifiable {
        let id: UUID
        let starts_at: Date
        let ends_at: Date?
        let note: String?
        let status: String
    }
    struct Engagement: Decodable { let status: String; let appointments: [Appointment] }
    struct Proposal: Decodable, Identifiable {
        let id, requested_by: UUID
        let starts_at: Date
        let ends_at: Date?
        let note: String?
        let status: String
    }
    struct Reopening: Decodable, Identifiable {
        let id,requested_by: UUID
        let closure_version: Int
        let message,status: String
    }
    let id: UUID
    let status, conversation_state: String
    let is_primary: Bool
    let closed_by: UUID?
    let closed_reason,close_action: String?
    let closure_version: Int
    let job: Job?
    let engagement: Engagement?
    let proposals: [Proposal]
    let reopenings: [Reopening]
    var active: Bool { is_primary && conversation_state == "open" && ["submitted","negotiating","accepted"].contains(status) }
    var stage: Int? {
        if close_action == "waitlist_retired" { return nil }
        if status == "completed" { return 3 }
        if !is_primary || conversation_state == "closed" { return nil }
        return status == "accepted" ? 2 : active ? 1 : 0
    }
    static let stages = ["Offen", "Reserviert", "Vereinbart", "Abgeschlossen"]
    var label: String {
        if let stage { return Self.stages[stage] }
        switch status {
        case "withdrawn": return "Zurückgezogen"
        case "rejected": return "Abgelehnt"
        default: return "Beendet"
        }
    }
    var appointments: [Appointment] { (engagement?.appointments ?? []).filter { $0.status == "scheduled" }.sorted { $0.starts_at < $1.starts_at } }
    var pending: [Proposal] { proposals.filter { $0.status == "pending" }.sorted { $0.starts_at < $1.starts_at } }
}

enum ChatActivityService {
    static let client = JobBridgeSupabaseClient.shared

    nonisolated static func avatar(_ value: String?) -> URL? {
        guard let value, !value.isEmpty, !value.hasPrefix("//"),
              let url = URL(string: value, relativeTo: URL(string: "https://app.workfa.re/"))?.absoluteURL,
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
        return url
    }

    static func person(_ id: UUID) async throws -> ChatPerson {
        let people: [ChatPerson] = try await client.rpc("get_activity_partner_profiles", params: ["p_application_ids": [id]])
            .execute().value
        guard let person = people.first else { throw ConversationError(reason: "Dieses Profil ist nicht mehr verfügbar.") }
        return person
    }
    static func activity(_ id: UUID) async throws -> ChatActivity {
        try await client.from("applications").select("""
        id,status,is_primary,conversation_state,closed_by,closed_reason,close_action,closure_version,
        job:jobs!applications_job_id_fkey(id,posted_by,title,description,public_location_label,wage_hourly,payment_type,job_kind),
        engagement:job_engagements!job_engagements_application_id_fkey(status,appointments:job_appointments(id,starts_at,ends_at,note,status)),
        proposals:job_appointment_requests(id,requested_by,starts_at,ends_at,note,status),
        reopenings:conversation_reopen_requests(id,requested_by,closure_version,message,status)
        """).eq("id", value: id).single().execute().value
    }
    static func contacts() async throws -> [ChatSavedContact] { try await client.rpc("chat_contacts").execute().value }

    static func saveContact(_ id: UUID, save: Bool) async throws {
        try await client.rpc("chat_save_contact", params: ["p_application_id": .string(id.uuidString), "p_save": AnyJSON.bool(save)]).execute()
    }
    nonisolated struct Receipt: Decodable { let ok: Bool?; let error: String?; let message: MemberMessage? }
    static func mutate(_ name: String, _ args: [String:String]) async throws -> Receipt {
        let result: Receipt = try await client.rpc(name, params: args).execute().value
        guard result.ok == true else { throw ConversationError(reason: result.error ?? "Die Änderung wurde nicht bestätigt.") }
        return result
    }
    static func photo(_ id: UUID, direct: Bool) async throws -> Data {
        let result: String? = try await client.rpc(direct ? "chat_direct_read_photo" : "chat_read_photo", params: ["p_message_id": id]).execute().value
        guard let result, let data = Data(base64Encoded: result), data.count <= 393_216 else {
            throw ConversationError(reason: "Foto nicht verfügbar.")
        }
        return data
    }
}
