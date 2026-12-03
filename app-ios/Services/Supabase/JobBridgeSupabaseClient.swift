//
//  JobBridgeSupabaseClient.swift
//  app-ios
//
//  Created by Codex on 26.06.26.
//

import Foundation
import Supabase

enum JobBridgeSupabaseClient {
    nonisolated static let projectURL = URL(string: "https://fqaditikccbxivpxukxp.supabase.co")!
    nonisolated static let publishableKey = "sb_publishable_PZ_NEBtb7fHdRyXvUt3tdQ_3x6tsJqP"
    nonisolated static let shared = SupabaseClient(
        supabaseURL: projectURL,
        supabaseKey: publishableKey,
        options: .init(auth: .init(emitLocalSessionAsInitialSession: true))
    )
}
