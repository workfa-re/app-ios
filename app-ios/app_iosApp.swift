//
//  app_iosApp.swift
//  app-ios
//
//  Created by Rezan Yalçin on 23.03.26.
//

import SwiftUI

@main
struct app_iosApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(JobBridgeVoIP.self) private var pushDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
