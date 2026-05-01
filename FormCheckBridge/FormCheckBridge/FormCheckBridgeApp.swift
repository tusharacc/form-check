import SwiftUI

@main
struct FormCheckBridgeApp: App {
    @StateObject private var bridge = BridgeController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(bridge)
                .onAppear { bridge.start() }
        }
    }
}
