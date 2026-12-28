import Foundation
import Supabase

enum PaymentReports {
    enum Failure: Error {
        case unavailable, rejected, invalid
    }

    /// The server verifies the order. The client never submits an amount, counterparty or state.
    static func receipt(for payment: UUID, identity: PayIdentity, submitting draft: PaymentReportDraft? = nil) async throws -> PaymentReceipt {
        let client = JobBridgeSupabaseClient.shared
        guard identity.role == "job_seeker", client.auth.currentSession?.user.id == identity.owner else {
            throw Failure.rejected
        }
        var params = ["p_owner_id": identity.owner.uuidString, "p_payment_id": payment.uuidString]
        if let draft {
            guard draft.isValid, let issue = draft.issue else { throw Failure.invalid }
            params["p_request_id"] = draft.requestID.uuidString
            params["p_reason"] = issue.rawValue
            params["p_details"] = draft.details
        }
        let name = draft == nil ? "get_my_payment_report" : "report_jobbridge_payment"
        let result: PaymentReceipt
        do {
            result = try await client.rpc(name, params: params).execute().value
        } catch let error as PostgrestError where ["PGRST202", "42883"].contains(error.code ?? "") {
            throw Failure.unavailable
        }
        try Task.checkCancellation()
        guard client.auth.currentSession?.user.id == identity.owner else { throw Failure.rejected }
        if result.error == "invalid" { throw Failure.invalid }
        if result.error == "not_available" { throw Failure.rejected }
        guard result.matches(owner: identity.owner, payment: payment, submitted: draft != nil) else {
            throw Failure.unavailable
        }
        return result
    }
}
