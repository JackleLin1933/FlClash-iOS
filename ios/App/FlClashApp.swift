import SwiftUI

@main
struct FlClashApp: App {
    @StateObject private var profileStore = ProfileStore()
    @StateObject private var vpnManager = VPNManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(profileStore)
                .environmentObject(vpnManager)
        }
    }
}
