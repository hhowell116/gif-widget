//
//  GIFWidgetApp.swift
//  GIFWidget
//

import SwiftUI

@main
struct GIFWidgetApp: App {
    init() {
        MemoryMonitor.shared.start()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        Breadcrumbs.log("launch \(version)")
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
