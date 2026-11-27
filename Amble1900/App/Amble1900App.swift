import SwiftUI

@main
struct Amble1900App: App {
    @State private var player = PlayerService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(player)
                .tint(Theme.accent)
        }
    }
}
