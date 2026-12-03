import Foundation
import Supabase

nonisolated enum PayEnvironment: String, Decodable {
    case live, sandbox, local, disabled
}

nonisolated struct BuyerPaySettings: Decodable {
    struct Method: Decodable {
        let brand: String?
        let last4: String?
        let expiryMonth: Int?
        let expiryYear: Int?
    }
    let kind: PayEnvironment
    let buyerReady: Bool
    let pendingRemoval: Bool?
    let featureEnabled: Bool
    let setupEnabled: Bool?
    let method: Method?
}

nonisolated struct RecipientPaySettings: Decodable {
    let kind: PayEnvironment
    let status: String
    let payoutsEnabled: Bool
    let eligibility: String?
    let featureEnabled: Bool?
    let setupEnabled: Bool?
    let canStart: Bool?
    let checkedAt: String?
    let requirementCount: Int?
}

nonisolated struct PayEarningsSummary: Decodable {
    struct Earnings: Decodable {
        let scope: String
        let confirmedCents: Int
        let refundedCents: Int
        let underReviewCents: Int
        let paidJobs: Int
    }
    struct Payment: Decodable, Identifiable {
        let id: UUID
        let title: String
        let state: String
        let earningsCents: Int
        let updatedAt: String?
    }
    let ownerId: UUID
    let kind: PayEnvironment
    let currency: String
    let earnings: Earnings
    let recentPayments: [Payment]

    func belongs(to owner: UUID, in environment: PayEnvironment) -> Bool {
        ownerId == owner && kind == environment && currency == "eur"
            && earnings.scope == "confirmed_workfare_payments"
            && min(earnings.confirmedCents, earnings.underReviewCents, earnings.refundedCents, earnings.paidJobs) >= 0
            && recentPayments.allSatisfy { $0.earningsCents >= 0 }
    }
}

enum WorkfarePayData {
    enum Overview {
        case buyer(BuyerPaySettings)
        case recipient(RecipientPaySettings, PayEarningsSummary?)
        case guardian
        case unavailable
    }

    static func overview(owner: UUID, role: String) async throws -> Overview {
        let client = JobBridgeSupabaseClient.shared
        guard client.auth.currentSession?.user.id == owner else { throw CancellationError() }
        do { return try await resolve(role: role, owner: owner) }
        catch let error as PostgrestError where ["PGRST202", "42883", "42P01"].contains(error.code ?? "") {
            return .unavailable
        }
    }

    private static func resolve(role: String, owner: UUID) async throws -> Overview {
        let client = JobBridgeSupabaseClient.shared
        switch role {
        case "job_provider":
            let settings: BuyerPaySettings = try await client.rpc("get_payment_settings_snapshot").execute().value
            return .buyer(settings)
        case "job_seeker":
            let settings: RecipientPaySettings = try await client.rpc("get_recipient_settings_snapshot").execute().value
            guard settings.kind != .disabled else { return .recipient(settings, nil) }
            let summary: PayEarningsSummary? = try? await client.rpc("get_my_recipient_payment_summary").execute().value
            return .recipient(settings, summary.flatMap { $0.belongs(to: owner, in: settings.kind) ? $0 : nil })
        case "guardian": return .guardian
        default: return .unavailable
        }
    }
}
