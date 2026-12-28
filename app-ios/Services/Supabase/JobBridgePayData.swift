import Foundation
import Supabase

enum JobBridgePayData {
    static func overview(for identity: PayIdentity) async throws -> PayOverview {
        let client = JobBridgeSupabaseClient.shared
        guard client.auth.currentSession?.user.id == identity.owner else { throw CancellationError() }
        do {
            let result = try await resolve(identity)
            try Task.checkCancellation()
            guard client.auth.currentSession?.user.id == identity.owner else { throw CancellationError() }
            return result
        } catch let error as PostgrestError where ["PGRST202", "42883", "42P01"].contains(error.code ?? "") {
            return .unavailable
        }
    }

    private static func resolve(_ identity: PayIdentity) async throws -> PayOverview {
        let client = JobBridgeSupabaseClient.shared
        switch identity.role {
        case "job_provider":
            let settings: BuyerPaySettings = try await client.rpc("get_payment_settings_snapshot").execute().value
            return settings.kind == .disabled ? .unavailable : .buyer(settings)
        case "job_seeker":
            let settings: RecipientPaySettings = try await client.rpc("get_recipient_settings_snapshot").execute().value
            guard settings.kind != .disabled else { return .unavailable }
            try Task.checkCancellation()
            guard client.auth.currentSession?.user.id == identity.owner else { throw CancellationError() }
            let summary: PayEarningsSummary? = try? await client.rpc("get_my_recipient_payment_summary").execute().value
            return .recipient(settings, summary.flatMap { $0.belongs(to: identity.owner, in: settings.kind) ? $0 : nil })
        case "guardian": return .guardian
        default: return .unavailable
        }
    }
}
