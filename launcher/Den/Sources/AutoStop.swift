import AppIntents
import Foundation

/// Stops the playtime clock without opening Den. Meant to be run by an iOS Shortcuts
/// automation: "When LiveContainer is closed → End play session".
/// It only marks when the game ended; Den files the session the next time it opens.
enum AutoStop {
    static let pendingKey = "den.pending"
    static let lastRunKey = "den.autoStopLastRun"
    /// LiveContainer may restart itself right after a launch, so very early closes are ignored.
    static let ignoreFirst: TimeInterval = 30

    /// Returns a short line for the Shortcuts result.
    static func stopNow(_ now: Date = Date()) -> String {
        let d = UserDefaults.standard
        d.set(now, forKey: lastRunKey)
        guard let data = d.data(forKey: pendingKey),
              var p = try? JSONDecoder().decode(PendingLaunch.self, from: data) else {
            return "No game was running from Den."
        }
        if p.end != nil { return "Already stopped." }
        if now.timeIntervalSince(p.start) < ignoreFirst { return "Game just started, clock keeps running." }
        p.end = now
        if let out = try? JSONEncoder().encode(p) { d.set(out, forKey: pendingKey) }
        return "Playtime clock stopped."
    }

    static var lastRun: Date? { UserDefaults.standard.object(forKey: lastRunKey) as? Date }
}

struct EndPlaySessionIntent: AppIntent {
    static var title: LocalizedStringResource = "End play session"
    static var description = IntentDescription("Stops Den's playtime clock for the game you were playing. Add it to a Shortcuts automation that runs when LiveContainer is closed.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: AutoStop.stopNow())
    }
}

struct DenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: EndPlaySessionIntent(),
                    phrases: ["End play session in \(.applicationName)"],
                    shortTitle: "End play session",
                    systemImageName: "stopwatch")
    }
}
