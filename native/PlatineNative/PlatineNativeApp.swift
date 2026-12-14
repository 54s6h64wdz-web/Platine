//
//  PlatineNativeApp.swift
//  PlatineNative
//
//  Created by BESSAIH Mounir on 08/12/2026.
//

import SwiftUI

@main
struct PlatineNativeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear { Mac.setUpWindows() }
        }
    }
}
