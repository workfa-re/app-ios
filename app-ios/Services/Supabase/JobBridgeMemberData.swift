import Foundation
import Supabase

nonisolated struct MemberConversation: Identifiable, Hashable {
    let id: UUID
    let title: String
    let partner: String?
    let preview: String?
    let unread: Int
    let canWrite: Bool
    var lastActivity: Date? = nil
    var avatarURL: URL? = nil
    var lastMessageAt: Date? = nil
    var partnerID: UUID? = nil
    var isDirect = false
}

nonisolated struct MemberMessage: Decodable, Identifiable, Equatable {
    let id: UUID
    let senderID: UUID
    let content: String
    let createdAt: String
    let deletedAt: String?
    let readAt: String?
    let kind: String
    var hasPhoto: Bool? = nil

    enum CodingKeys: String, CodingKey {
        case id, content, kind
        case hasPhoto = "has_photo"
        case senderID = "sender_id", createdAt = "created_at", deletedAt = "deleted_at", readAt = "read_at"
    }
}

struct JobBridgeMemberData {
    static let pageSize = 30
    private let client = JobBridgeSupabaseClient.shared

    func jobs(for userID: UUID, profile: MemberProfile, offset: Int, providerID: UUID? = nil,
              discovery: JobDiscovery = JobDiscovery()) async throws -> [MemberJob] {
        if discovery.hasSearch && discovery.titlePattern == nil { return [] }
        var jobs = try await availableJobRows(for: userID, profile: profile, offset: offset, providerID: providerID, discovery: discovery)
        guard !jobs.isEmpty else { return [] }
        let jobIDs = jobs.map(\.id)
        let marketIDs = Set(jobs.compactMap(\.marketID))
        async let creators = try? jobCreators(ids: jobIDs)
        async let markets = jobMarkets(ids: marketIDs)
        let (creatorMap, marketMap) = await (creators, markets)
        for index in jobs.indices {
            jobs[index].creator = creatorMap?[jobs[index].id]
            jobs[index].marketName = jobs[index].marketID.flatMap { marketMap[$0] }
        }
        return jobs
    }

    private func availableJobRows(for userID: UUID, profile: MemberProfile, offset: Int,
                                  providerID: UUID?, discovery: JobDiscovery) async throws -> [MemberJob] {
        var columns: PhotoColumns = Date.now >= Self.nextPhotoColumnCheck ? .gallery : Self.availablePhotoColumns
        while true {
            do {
                return try await jobRows(for: userID, profile: profile, offset: offset, providerID: providerID,
                                         discovery: discovery, photoColumns: columns)
            } catch let error as PostgrestError where ["42703", "PGRST204"].contains(error.code ?? "") {
                if columns == .gallery && error.message.contains("photo_ids") { columns = .preview }
                else if columns != .none && error.message.contains("preview_image_url") { columns = .none }
                else { throw error }
                Self.availablePhotoColumns = columns
                Self.nextPhotoColumnCheck = .now.addingTimeInterval(15 * 60)
            }
        }
    }

    private enum PhotoColumns: String { case gallery = ",preview_image_url,photo_ids", preview = ",preview_image_url", none = "" }
    private static var availablePhotoColumns: PhotoColumns = .gallery
    private static var nextPhotoColumnCheck = Date.distantPast

    private func jobRows(for userID: UUID, profile: MemberProfile, offset: Int,
                         providerID: UUID?, discovery: JobDiscovery, photoColumns: PhotoColumns) async throws -> [MemberJob] {
        let fields = "id,title,description,place:public_location_label,wage:wage_hourly,payment:payment_type,"
            + "category,kind:job_kind,recurrence:recurrence_rule,status,published:created_at,marketID:market_id,"
            + "latitude:public_lat,longitude:public_lng,reach" + photoColumns.rawValue
        let query: PostgrestFilterBuilder
        if profile.isProvider {
            query = client.from("jobs")
                .select(fields + ",completedAt:completed_at,filledBy:filled_by,"
                          + "active:applications!applications_job_id_fkey(id,status,is_primary,conversation_state)")
                .eq("posted_by", value: userID)
                .in("active.status", values: ["submitted", "negotiating", "accepted"])
            _ = query.order("created_at", ascending: false, referencedTable: "active")
                .order("id", ascending: false, referencedTable: "active").limit(1, referencedTable: "active")
        } else {
            query = client.from("jobs")
                .select(fields + ",applied:applications!applications_job_id_fkey()")
                .eq("status", value: "open").neq("posted_by", value: userID)
                .eq("applied.user_id", value: userID).is("applied", value: nil)
            if let market = profile.marketID {
                _ = query.or("market_id.eq.\(market.uuidString),reach.eq.extended")
            } else {
                _ = query.eq("reach", value: "extended")
            }
        }
        // Apply filters before pagination, including requests from the end of the list.
        if let pattern = discovery.titlePattern { _ = query.ilike("title", pattern: pattern) }
        if let category = discovery.filters.category {
            if category == .other {
                _ = query.or("category.is.null,category.eq.other")
            } else {
                _ = query.eq("category", value: category.rawValue)
            }
        }
        if let frequency = discovery.filters.frequency { _ = query.eq("job_kind", value: frequency.rawValue) }
        if let pricing = discovery.filters.pricing { _ = query.eq("payment_type", value: pricing.rawValue) }
        if let providerID {
            _ = query.eq("posted_by", value: providerID).eq("status", value: "open")
        }
        if !profile.isProvider || providerID != nil {
            _ = query.is("completed_at", value: nil)
                .or("expires_at.is.null,expires_at.gt.\(Date.now.ISO8601Format())")
        }
        return try await query.order("created_at", ascending: false).order("id", ascending: false)
            .range(from: offset, to: offset + Self.pageSize - 1).execute().value
    }

    func visibleCreator(for jobID: UUID) async throws -> JobCreator? {
        try await jobCreators(ids: [jobID])[jobID]
    }

    private func jobCreators(ids: [UUID]) async throws -> [UUID: JobCreator] {
        let creators: [JobCreator] = try await client.rpc("get_visible_job_creator_summaries", params: ["p_job_ids": ids])
            .execute().value
        return Dictionary(creators.map { ($0.job_id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func jobMarkets(ids: Set<UUID>) async -> [UUID: String] {
        guard !ids.isEmpty else { return [:] }
        nonisolated struct Market: Decodable { let id: UUID; let display_name: String?; let city: String? }
        let markets: [Market]? = try? await client.from("regions_live").select("id,display_name,city")
            .in("id", values: Array(ids)).execute().value
        return (markets ?? []).reduce(into: [:]) { $0[$1.id] = $1.display_name ?? $1.city }
    }

    private nonisolated struct InboxSummary: Decodable {
        let application_id: UUID
        let last_message_preview: String?
        let last_activity_at: Date?
        let last_message_at: Date?
        let unread_count: Int?
    }

    private nonisolated struct ChatApplication: Decodable {
        nonisolated struct Job: Decodable { let title: String }
        let id: UUID
        let status: String
        let is_primary: Bool
        let conversation_state: String
        let job: Job?
    }

    private nonisolated struct ChatPartner: Decodable {
        let profile_id: UUID
        let application_id: UUID
        let full_name: String?
        let company_name: String?

        let avatar_url: String?
        var photo: URL? {
            guard let raw = avatar_url, !raw.isEmpty, !raw.hasPrefix("//"),
                  let url = URL(string: raw, relativeTo: JobBridgeWeb.app)?.absoluteURL,
                  url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
            return url
        }

        var name: String? {
            [company_name, full_name].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
    }

    private var chatFields: String { "id,status,is_primary,conversation_state,job:jobs!applications_job_id_fkey(title)" }

    private func chatPartners(for ids: [UUID]) async -> [UUID: ChatPartner] {
        let partners: [ChatPartner]? = try? await client.rpc("get_activity_partner_profiles", params: [
            "p_application_ids": ids.map(\.uuidString)
        ]).select("application_id,profile_id,full_name,company_name,avatar_url").execute().value
        return (partners ?? []).reduce(into: [:]) { $0[$1.application_id] = $1 }
    }

    func conversations(offset: Int, matching id: UUID? = nil) async throws -> [MemberConversation] {
        let query = try client.rpc("get_activity_inbox_summaries")
        if let id { _ = query.eq("application_id", value: id) }
        let summaries: [InboxSummary] = try await query
            .select("application_id,last_message_preview,last_message_at,last_activity_at,unread_count")
            .order("last_activity_at", ascending: false).order("application_id")
            .range(from: offset, to: offset + Self.pageSize - 1).execute().value
        guard !summaries.isEmpty else { return [] }
        let ids = summaries.map(\.application_id)
        async let names = chatPartners(for: ids)
        let applications: [ChatApplication] = try await client.from("applications")
            .select(chatFields).in("id", values: ids).execute().value
        let byID = Dictionary(uniqueKeysWithValues: applications.map { ($0.id, $0) })
        let contacts = await names
        return summaries.map { summary in
            let row = byID[summary.application_id]
            return MemberConversation(id: summary.application_id, title: row?.job?.title ?? "Gespräch zum Job",
                                      partner: contacts[summary.application_id]?.name, preview: summary.last_message_preview,
                                      unread: summary.unread_count ?? 0,
                                      canWrite: row?.conversation_state == "open" && row?.is_primary == true
                                          && ["submitted", "negotiating", "accepted"].contains(row?.status ?? ""),
                                      lastActivity: summary.last_activity_at, avatarURL: contacts[summary.application_id]?.photo,
                                      lastMessageAt: summary.last_message_at, partnerID: contacts[summary.application_id]?.profile_id)
        }
    }

    func writableConversations() async throws -> [MemberConversation] {
        var result: [MemberConversation] = []
        var offset = 0
        while true {
            try Task.checkCancellation()
            // Application RLS exposes only the signed-in seeker and the owner of the related job.
            let rows: [ChatApplication] = try await client.from("applications").select(chatFields)
                .eq("conversation_state", value: "open").eq("is_primary", value: true)
                .in("status", values: ["submitted", "negotiating", "accepted"])
                .order("last_activity_at", ascending: false).order("id")
                .range(from: offset, to: offset + Self.pageSize - 1).execute().value
            guard !rows.isEmpty else { break }
            let contacts = await chatPartners(for: rows.map(\.id))
            for row in rows {
                result.append(MemberConversation(id: row.id, title: row.job?.title ?? "Gespräch zum Job",
                                                partner: contacts[row.id]?.name, preview: nil, unread: 0, canWrite: true,
                                                avatarURL: contacts[row.id]?.photo, partnerID: contacts[row.id]?.profile_id))
            }
            offset += rows.count
            if rows.count < Self.pageSize { break }
        }
        var seen = Set<UUID>()
        return result.filter { seen.insert($0.id).inserted }
    }

    func writable(_ id: UUID) async throws -> Bool {
        let rows: [ChatApplication] = try await client.from("applications")
            .select(chatFields).eq("id", value: id).limit(1).execute().value
        guard let row = rows.first else { return false }
        return row.conversation_state == "open" && row.is_primary
            && ["submitted", "negotiating", "accepted"].contains(row.status)
    }

    func observeMessages(in conversation: MemberConversation, onChange: @escaping @MainActor (MemberMessage?) async -> Void) async {
        let id = conversation.id
        let channel = client.channel("ios-chat-" + id.uuidString + "-" + UUID().uuidString)
        let events = channel.postgresChange(AnyAction.self, schema: "public", table: conversation.isDirect ? "chat_direct_messages" : "messages",
                                            filter: .eq(conversation.isDirect ? "thread_id" : "application_id", value: id.uuidString))
        do {
            try await channel.subscribeWithError()
            for await event in events {
                if Task.isCancelled { break }
                let row: MemberMessage?
                switch event {
                case .insert(let change): row = try? change.decodeRecord(as: MemberMessage.self,decoder: JSONDecoder())
                case .update(let change): row = try? change.decodeRecord(as: MemberMessage.self,decoder: JSONDecoder())
                case .delete: row = nil
                }
                await onChange(row)
            }
        } catch { /* The foreground refresh also catches up after a network interruption. */ }
        await client.removeChannel(channel)
    }

    func messages(in conversation: MemberConversation, before oldest: MemberMessage? = nil) async throws -> [MemberMessage] {
        let query = client.from(conversation.isDirect ? "chat_direct_messages" : "messages").select("id,sender_id,content,created_at,deleted_at,read_at,kind,has_photo")
            .eq(conversation.isDirect ? "thread_id" : "application_id", value: conversation.id)
        if let oldest {
            _ = query.or("created_at.lt.\(oldest.createdAt),and(created_at.eq.\(oldest.createdAt),id.lt.\(oldest.id.uuidString))")
        }
        return try await query.order("created_at", ascending: false).order("id", ascending: false)
            .limit(Self.pageSize).execute().value
    }

    func markRead(_ conversation: MemberConversation) async throws -> Bool {
        nonisolated struct Receipt: Decodable { let ok: Bool }
        let receipt: Receipt = try await client.rpc(conversation.isDirect ? "chat_direct_mark_read" : "mark_application_messages_read", params: [
            (conversation.isDirect ? "p_thread" : "p_application_id"): conversation.id.uuidString
        ]).execute().value
        return receipt.ok
    }

    func send(_ text: String, in conversation: MemberConversation, nonce: UUID) async throws -> MemberMessage {
        nonisolated struct Receipt: Decodable {
            let ok: Bool
            let message: MemberMessage?
            let error: String?
        }
        let response: Receipt = try await client.rpc(conversation.isDirect ? "chat_direct_send" : "send_application_message", params: [
            (conversation.isDirect ? "p_thread" : "p_application_id"): conversation.id.uuidString, "p_content": text, "p_client_nonce": nonce.uuidString
        ]).execute().value
        guard response.ok, let message = response.message else {
            throw ConversationError(reason: response.error ?? "Die Nachricht konnte nicht gesendet werden.")
        }
        return message
    }
}

struct ConversationError: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}
