import SwiftUI
import AppKit

@main
struct NewtonBridgeApp: App {
    @StateObject private var model = AppModel()

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("NewtonBridge") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
                .tint(.newtonGreen)
        }
        .windowToolbarStyle(.unified)
    }
}
