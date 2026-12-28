import Foundation
import Supabase

nonisolated enum JobApplicationReadiness: Equatable {
    case ready, existing(UUID), guardianRequired, payoutRequired, unavailable(String)
}

private nonisolated struct ApplicationIssue: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
    static let session = ApplicationIssue("Bitte melde dich erneut an und öffne den Job noch einmal.")
    static let load = ApplicationIssue("Die Angaben zur Bewerbung konnten nicht geladen werden. Versuche es erneut.")
    static let uncertain = ApplicationIssue("Die Reservierung konnte nicht bestätigt werden. Prüfe den Stand erneut.")
}

struct JobApplicationService {
    private let currentUserID: () -> UUID?
    private let authenticatedDatabase: (UUID) async throws -> PostgrestClient

    init() {
        let auth = JobBridgeSupabaseClient.shared.auth
        currentUserID = { auth.currentSession?.user.id }
        authenticatedDatabase = { owner in
            let session: Session
            do { session = try await auth.session } catch { throw ApplicationIssue.session }
            guard session.user.id == owner else { throw ApplicationIssue.session }
            guard session.user.emailConfirmedAt != nil else {
                throw ApplicationIssue("Bitte bestätige zuerst deine E-Mail-Adresse.")
            }
            // Pin this operation to the identity that opened the sheet, including a network retry.
            return PostgrestClient(configuration: .init(
                url: JobBridgeSupabaseClient.projectURL.appending(path: "rest/v1"),
                headers: ["apikey": JobBridgeSupabaseClient.publishableKey,
                          "Authorization": "Bearer " + session.accessToken],
                retryEnabled: false
            ))
        }
    }

    init(currentUserID: @escaping () -> UUID?, authenticatedDatabase: @escaping (UUID) async throws -> PostgrestClient) {
        self.currentUserID = currentUserID
        self.authenticatedDatabase = authenticatedDatabase
    }

    static func payoutURL(jobID: UUID) -> URL {
        var url = URLComponents(url: JobBridgeWeb.payments, resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "returnTo", value: "/app-home/jobs?job=" + jobID.uuidString.lowercased())]
        return url.url!
    }

    func readiness(jobID: UUID, userID: UUID) async throws -> JobApplicationReadiness {
        try await withAccount(userID) { db in
            if let id = try await existing(db, jobID, userID) { return .existing(id) }
            async let jobs: [Job] = db.from("jobs").select("id,status,posted_by,expires_at")
                .eq("id", value: jobID).limit(1).execute().value
            async let profiles: [Profile] = db.from("profiles").select("account_type,birthdate")
                .eq("id", value: userID).limit(1).execute().value
            let (job, profile) = try await (jobs.first, profiles.first)
            guard profile?.account_type == "job_seeker" else { return .unavailable("Nur Jobsuchende können sich bewerben.") }
            guard let job else { return .unavailable("Dieser Job ist nicht mehr verfügbar.") }
            guard job.posted_by != userID else { return .unavailable("Du kannst dich nicht auf deinen eigenen Job bewerben.") }
            guard job.status == "open", job.expires_at.map({ $0 > Date() }) ?? true else {
                // A concurrent reservation by this account still belongs in its existing conversation.
                if let id = try await existing(db, jobID, userID) { return .existing(id) }
                return .unavailable(job.status == "reserved" ? "Dieser Job ist bereits reserviert." : "Dieser Job nimmt keine Bewerbungen mehr an.")
            }
            let guardian: Guardian = try await db.rpc("get_guardian_application_access").execute().value
            if !guardian.canApply {
                guard let age = profile?.age, (14...20).contains(age) else {
                    return .unavailable("Für eine Bewerbung brauchst du ein vollständiges Profil und musst 14 bis 20 Jahre alt sein.")
                }
                return age < 18 ? .guardianRequired : .unavailable("Dein Profil ist für Bewerbungen noch nicht freigegeben.")
            }
            let payout: PayoutGate = try await db.rpc("get_recipient_settings_snapshot").execute().value
            return payout.featureEnabled && payout.status != "ready" ? .payoutRequired : .ready
        }
    }

    static func isValidMessage(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || (trimmed.unicodeScalars.count >= 3 && trimmed.utf16.count <= 1200)
    }

    func submit(jobID: UUID, userID: UUID, message: String) async throws -> JobApplicationReadiness {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = trimmed.isEmpty ? "Ich interessiere mich für diesen Job." : trimmed
        guard Self.isValidMessage(message) else {
            throw ApplicationIssue("Deine Nachricht muss zwischen 3 und 1.200 Zeichen lang sein.")
        }
        return try await withAccount(userID) { db in
            if let id = try await existing(db, jobID, userID) { return .existing(id) }
            try checkAccount(userID)
            let result: Reservation
            do {
                result = try await db.rpc("submit_job_application", params: [
                    "p_job_id": jobID.uuidString.lowercased(), "p_message": note
                ]).execute().value
            } catch {
                try checkAccount(userID)
                if let error = error as? PostgrestError {
                    if error.code == "42501", error.message == "GUARDIAN_CONSENT_REQUIRED" { return .guardianRequired }
                    if error.message.contains("RECIPIENT_SETUP_REQUIRED") { return .payoutRequired }
                }
                if let id = try? await existing(db, jobID, userID) { return .existing(id) }
                throw ApplicationIssue.uncertain
            }
            if result.ok == true, result.is_primary == true, let app = result.application,
               Self.writableStatuses.contains(app.status), app.is_primary != false,
               app.conversation_state.map({ $0 == "open" }) ?? true,
               app.job_id.map({ $0 == jobID }) ?? true, app.user_id.map({ $0 == userID }) ?? true {
                return .existing(app.id)
            }
            guard result.ok == false else { throw ApplicationIssue.uncertain }
            if result.error == "GUARDIAN_CONSENT_REQUIRED" || result.error == "Vor der Bewerbung fehlt die aktive Elternbestätigung." {
                return .guardianRequired
            }
            if result.error == "RECIPIENT_SETUP_REQUIRED" { return .payoutRequired }
            // The server checks another reservation before checking duplicate applications.
            if let id = try await existing(db, jobID, userID) { return .existing(id) }
            if result.code == "job_reserved" || result.error?.contains("bereits reserviert") == true {
                return .unavailable("Dieser Job ist bereits reserviert.")
            }
            switch result.error {
            case "Job nicht gefunden.", "Dieser Job nimmt derzeit keine Bewerbungen an.":
                return .unavailable("Dieser Job nimmt keine Bewerbungen mehr an.")
            case "Nur Jobsuchende können sich bewerben.": return .unavailable("Nur Jobsuchende können sich bewerben.")
            case "Du kannst dich nicht auf deinen eigenen Job bewerben.": return .unavailable("Du kannst dich nicht auf deinen eigenen Job bewerben.")
            case "Nicht authentifiziert.": throw ApplicationIssue.session
            default: throw ApplicationIssue.uncertain
            }
        }
    }

    func conversation(applicationID: UUID) async throws -> MemberConversation {
        guard let owner = currentUserID() else { throw ApplicationIssue.session }
        return try await withAccount(owner) { db in
            let rows: [ThreadRow] = try await db.from("applications").select(Self.threadFields)
                .eq("id", value: applicationID).limit(1).execute().value
            guard let row = rows.first else { throw ApplicationIssue("Du hast keinen Zugriff auf dieses Gespräch.") }
            return await thread(row, database: db)
        }
    }

    func providerHistory(jobID: UUID, userID: UUID) async throws -> MemberConversation? {
        try await withAccount(userID) { db in
            func candidate(activeOnly: Bool) async throws -> ThreadRow? {
                let query = db.from("applications").select(Self.threadStateFields + ",job:jobs!applications_job_id_fkey!inner(title,posted_by)")
                    .eq("job_id", value: jobID).eq("job.posted_by", value: userID)
                if activeOnly {
                    _ = query.eq("is_primary", value: true).eq("conversation_state", value: "open").in("status", values: Self.writableStatuses)
                } else {
                    _ = query.neq("status", value: "waitlisted")
                }
                let rows: [ThreadRow] = try await query.order("created_at", ascending: false).order("id").limit(1).execute().value
                return rows.first
            }
            if let active = try await candidate(activeOnly: true) { return await thread(active, database: db) }
            guard let row = try await candidate(activeOnly: false) else { return nil }
            return await thread(row, database: db)
        }
    }

    private func existing(_ db: PostgrestClient, _ job: UUID, _ owner: UUID) async throws -> UUID? {
        let rows: [Identifier] = try await db.from("applications").select("id")
            .eq("job_id", value: job).eq("user_id", value: owner).limit(1).execute().value
        return rows.first?.id
    }

    private func thread(_ row: ThreadRow, database: PostgrestClient) async -> MemberConversation {
        let contacts: [Partner]? = try? await database.rpc("get_activity_partner_profiles", params: [
            "p_application_ids": [row.id.uuidString]
        ]).select("application_id,company_name,full_name").execute().value
        let partner = contacts?.first { $0.application_id == row.id }
        let name = [partner?.company_name, partner?.full_name].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        return MemberConversation(id: row.id, title: row.job?.title ?? "Gespräch zum Job", partner: name,
                                  preview: nil, unread: 0, canWrite: row.is_primary && row.conversation_state == "open" && Self.writableStatuses.contains(row.status))
    }

    private func checkAccount(_ owner: UUID) throws {
        try Task.checkCancellation()
        guard currentUserID() == owner else { throw ApplicationIssue.session }
    }

    private func withAccount<T>(_ owner: UUID, operation: (PostgrestClient) async throws -> T) async throws -> T {
        try checkAccount(owner)
        do {
            let db = try await authenticatedDatabase(owner)
            try checkAccount(owner)
            let value = try await operation(db)
            try checkAccount(owner)
            return value
        } catch {
            try checkAccount(owner)
            if let issue = error as? ApplicationIssue { throw issue }
            throw ApplicationIssue.load
        }
    }

    private nonisolated static let writableStatuses = ["submitted", "negotiating", "accepted"]
    private nonisolated static let threadStateFields = "id,is_primary,conversation_state,status"
    private nonisolated static let threadFields = threadStateFields + ",job:jobs!applications_job_id_fkey(title)"

    private nonisolated struct Identifier: Decodable { let id: UUID }
    private nonisolated struct Guardian: Decodable { let canApply: Bool }
    private nonisolated struct PayoutGate: Decodable { let featureEnabled: Bool; let status: String }
    private nonisolated struct Job: Decodable { let id: UUID; let posted_by: UUID; let status: String; let expires_at: Date? }
    private nonisolated struct Partner: Decodable { let application_id: UUID; let company_name: String?; let full_name: String? }
    private nonisolated struct ThreadRow: Decodable {
        struct JobTitle: Decodable { let title: String }
        let id: UUID
        let is_primary: Bool
        let status: String
        let conversation_state: String
        let job: JobTitle?
    }
    private nonisolated struct Reservation: Decodable {
        struct Application: Decodable {
            let id: UUID
            let status: String
            let job_id: UUID?
            let user_id: UUID?
            let is_primary: Bool?
            let conversation_state: String?
        }
        let ok: Bool?
        let is_primary: Bool?
        let application: Application?
        let code: String?
        let error: String?
    }
    private nonisolated struct Profile: Decodable {
        let account_type: String?
        let birthdate: String?
        var age: Int? {
            guard let birthdate else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
            let date = ISO8601DateFormatter()
            date.formatOptions = [.withFullDate]
            date.timeZone = calendar.timeZone
            guard let birth = date.date(from: birthdate) else { return nil }
            return calendar.dateComponents([.year], from: calendar.startOfDay(for: birth), to: calendar.startOfDay(for: Date())).year
        }
    }
}
