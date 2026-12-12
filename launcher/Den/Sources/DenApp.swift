import SwiftUI

@main
struct DenApp: App {
    @StateObject private var library = Library()
    @StateObject private var controller = ControllerInput()
    @Environment(\.scenePhase) private var phase
    @State private var wasInBackground = false

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(library)
                .environmentObject(controller)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onAppear {
                    // A cold start after a launch means the game ended while Den was closed.
                    library.closePendingSession()
                    _ = library.syncShared(autoAddGames: true)
                    Task { await library.fetchAllMissing() }
                }
        }
        .onChange(of: phase) { _, newPhase in
            switch newPhase {
            case .background:
                wasInBackground = true
            case .active:
                if wasInBackground {
                    wasInBackground = false
                    library.closePendingSession()
                    _ = library.syncShared(autoAddGames: true)
                }
            default:
                break
            }
        }
    }
}
