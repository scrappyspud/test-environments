import SwiftUI

@main
struct DenApp: App {
    @StateObject private var library = Library()
    @StateObject private var controller = ControllerInput()
    @StateObject private var drive = GameDrive()
    @Environment(\.scenePhase) private var phase
    @State private var wasInBackground = false

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(library)
                .environmentObject(controller)
                .environmentObject(drive)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onAppear {
                    // A cold start after a launch means the game ended while Den was closed.
                    library.closePendingSession()
                    _ = library.syncShared(autoAddGames: true)
                    library.restoreSettings()
                    Task { await library.fetchAllMissing(); updateWidget() }
                }
                .onOpenURL { url in openLink(url) }
        }
        .onChange(of: phase) { _, newPhase in
            switch newPhase {
            case .background:
                wasInBackground = true
                drive.setActive(false)
                updateWidget()
            case .active:
                if wasInBackground {
                    wasInBackground = false
                    library.closePendingSession()
                    _ = library.syncShared(autoAddGames: true)
                    library.restoreSettings()
                }
                drive.setActive(true)
                drive.refresh()
                updateWidget()
            default:
                break
            }
        }
    }

    private func updateWidget() {
        WidgetBridge.update(library, attention: Attention.items(library, drive).count)
    }

    /// den://play?id=<folder> plays a game (from the widget), den://game?id= shows it, den://open just opens Den.
    private func openLink(_ url: URL) {
        guard url.scheme == "den" else { return }
        library.closePendingSession()
        let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value
        guard let id, let g = library.games.first(where: { $0.id == id }) else { return }
        library.focusedID = g.id
        if url.host == "play" {
            // let Den finish coming to the front before handing over to LiveContainer
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { library.launch(g) }
        }
    }
}
