//
//  PlatineNativeApp.swift
//  PlatineNative
//
//  Created by BESSAIH Mounir on 08/12/2026.
//

import SwiftUI

@main
struct PlatineNativeApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear { Mac.setUpWindows() }
        }
    }
}
