import Foundation
import Supabase

enum JobBridgePayData {
    static func overview(for identity: PayIdentity) async throws -> PayOverview {
        let client = JobBridgeSupabaseClient.shared
        try Task.checkCancellation()
        guard client.auth.currentSession?.user.id == identity.owner else { throw CancellationError() }
        switch identity.role {
        case "job_provider", "guardian": return .preview
        case "job_seeker": break
        default: return .unavailable
        }

        do {
            let response: EarningsResponse = try await client.rpc("get_my_recipient_payment_summary").execute().value
            try Task.checkCancellation()
            guard client.auth.currentSession?.user.id == identity.owner else { throw CancellationError() }
            guard let summary = response.summary(for: identity.owner) else { throw URLError(.cannotParseResponse) }
            return .earnings(summary)
        } catch let error as PostgrestError where ["PGRST202", "42883", "42P01"].contains(error.code ?? "")
            || ["PAYMENTS_DISABLED", "RECIPIENT_SEEKER_REQUIRED"].contains(error.message) {
            return .unavailable
        }
    }
}
