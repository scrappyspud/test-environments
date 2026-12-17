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

    // MARK: starting the clock from a Shortcuts automation (App Store games opened from anywhere)

    static let queuedKey = "den.queuedSessions"
    static let lastStartKey = "den.autoStartLastRun"
    static var lastStart: Date? { UserDefaults.standard.object(forKey: lastStartKey) as? Date }

    /// Sessions finished here while Den was closed; Den files them the next time it opens.
    static func takeQueued() -> [PlaySession] {
        let d = UserDefaults.standard
        guard let data = d.data(forKey: queuedKey),
              let list = try? JSONDecoder().decode([PlaySession].self, from: data) else { return [] }
        d.removeObject(forKey: queuedKey)
        return list
    }

    private static func queue(_ s: PlaySession) {
        let d = UserDefaults.standard
        var list = (d.data(forKey: queuedKey)).flatMap { try? JSONDecoder().decode([PlaySession].self, from: $0) } ?? []
        list.append(s)
        if let out = try? JSONEncoder().encode(list) { d.set(out, forKey: queuedKey) }
    }

    /// The shelf as Den last saved it (the action runs without Den's screen).
    private static func savedGames() -> [Game] {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("den-library.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Game].self, from: data)) ?? []
    }

    private static func fold(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// Starts the clock for an App Store game. With no name, uses your only App Store game.
    static func startNow(gameName: String?, _ now: Date = Date()) -> String {
        let d = UserDefaults.standard
        d.set(now, forKey: lastStartKey)
        let store = savedGames().filter(\.isStoreApp)
        let game: Game?
        if let n = gameName.map(fold), !n.isEmpty {
            game = store.first(where: { fold($0.displayName) == n || fold($0.name) == n })
                ?? store.first(where: { fold($0.displayName).contains(n) || n.contains(fold($0.displayName)) })
        } else {
            game = store.count == 1 ? store.first : nil
        }
        guard let game else {
            return store.isEmpty ? "No App Store games in Den yet." : "Which game? Type its name in the action's Game box."
        }
        if let data = d.data(forKey: pendingKey), let p = try? JSONDecoder().decode(PendingLaunch.self, from: data) {
            // started from Den a moment ago (Den opened it): keep that start. Several games can share one
            // app (PSP games in PPSSPP), so a game Den just started wins over the name typed in the action.
            if p.end == nil {
                if p.gameID == game.id { return "Clock already running for \(game.displayName)." }
                if now.timeIntervalSince(p.start) < 180, store.contains(where: { $0.id == p.gameID }) {
                    return "Clock already running for the game you started in Den."
                }
            }
            // another game's session that Den hasn't filed yet: keep it for Den
            let stop = min(p.end ?? now, now)
            if stop > p.start { queue(PlaySession(gameID: p.gameID, start: p.start, end: stop)) }
        }
        let p = PendingLaunch(gameID: game.id, start: now)
        if let out = try? JSONEncoder().encode(p) { d.set(out, forKey: pendingKey) }
        return "Playtime clock started for \(game.displayName)."
    }
}

struct EndPlaySessionIntent: AppIntent {
    static var title: LocalizedStringResource = "End play session"
    static var description = IntentDescription("Stops Den's playtime clock for the game you were playing. Add it to a Shortcuts automation that runs when LiveContainer is closed.")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: AutoStop.stopNow())
    }
}

struct StartPlaySessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Start play session"
    static var description = IntentDescription("Starts Den's playtime clock for an App Store game. Add it to a Shortcuts automation that runs when the game is opened. Leave Game empty if you have only one App Store game in Den.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Game")
    var game: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: AutoStop.startNow(gameName: game))
    }
}

struct DenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: EndPlaySessionIntent(),
                    phrases: ["End play session in \(.applicationName)"],
                    shortTitle: "End play session",
                    systemImageName: "stopwatch")
        AppShortcut(intent: StartPlaySessionIntent(),
                    phrases: ["Start play session in \(.applicationName)"],
                    shortTitle: "Start play session",
                    systemImageName: "play.circle")
    }
}
