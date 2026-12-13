import Foundation
import SwiftUI

/// Game details fetched on the device at runtime. Never stored in the repo.
struct GameMeta: Codable, Hashable {
    var name: String?
    var publisher: String?
    var developer: String?
    var summary: String?
    var intro: String?
    var releaseDate: Int?          // yyyymmdd
    var iconURL: String?
    var bannerURL: String?
    var screenshots: [String] = []
    var categories: [String] = []
    var players: Int?
    var ageRating: Int?
    var fetchedAt: Date = Date()

    var releaseText: String? {
        guard let r = releaseDate, r > 19000000 else { return nil }
        var c = DateComponents()
        c.year = r / 10000; c.month = (r / 100) % 100; c.day = r % 100
        guard let d = Calendar.current.date(from: c) else { return nil }
        return d.formatted(date: .long, time: .omitted)
    }
}

/// One game on the shelf. `id` is LiveContainer's folder name for the app ("<bundle id>.app").
struct Game: Codable, Identifiable, Hashable {
    var id: String
    var bundleID: String
    var name: String
    var titleID: String?
    var addedAt: Date = Date()
    var isShared: Bool = false
    var lcLastLaunched: Date?
    var meta: GameMeta?
    var customName: String?
    var heroChoice: Int?   // unused since 0.1.7 (the home screen cycles through all the art); kept so saved shelves still load
    /// Whether Play needs this game's file on the Game Drive. nil = yes for nxnative games (they have a title ID).
    var needsDrive: Bool?
    /// Added by itself from a romfs.id on the drive.
    var fromDrive: Bool?

    var displayName: String { customName ?? meta?.name ?? name }

    /// The main picture: the store banner, else the first screenshot.
    var heroURL: String? { meta?.bannerURL ?? meta?.screenshots.first }

    /// The home screen's slideshow: the banner first, then the screenshots.
    var heroSlides: [String] {
        guard let m = meta else { return [] }
        var out: [String] = []
        if let b = m.bannerURL { out.append(b) }
        out += m.screenshots.filter { $0 != m.bannerURL }
        return out
    }
}

struct PlaySession: Codable, Identifiable, Hashable {
    var id = UUID()
    var gameID: String
    var start: Date
    var end: Date
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

struct PendingLaunch: Codable {
    var gameID: String
    var start: Date
    /// Set by the "End play session" Shortcuts action when LiveContainer closes.
    var end: Date? = nil
}

enum TitleID {
    /// Finds a Switch title ID inside a string such as an nxnative bundle ID.
    static func find(in s: String) -> String? {
        let pattern = "0[14]00[0-9A-Fa-f]{12}"
        guard let r = s.range(of: pattern, options: .regularExpression) else { return nil }
        return s[r].uppercased()
    }
}

@MainActor
final class Library: ObservableObject {
    @Published var games: [Game] = []
    @Published var sessions: [PlaySession] = []
    @Published var focusedID: String?
    @Published var lastMessage: String?
    @Published var fetchingIDs: Set<String> = []

    var lcScheme: String { UserDefaults.standard.string(forKey: "den.lcScheme") ?? "livecontainer" }
    var region: String { UserDefaults.standard.string(forKey: "den.region") ?? "GB" }

    private let pendingKey = "den.pending"
    private let minSession: TimeInterval = 30
    private let maxSession: TimeInterval = 10 * 3600

    private var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var gamesURL: URL { docs.appendingPathComponent("den-library.json") }
    private var sessionsURL: URL { docs.appendingPathComponent("den-sessions.json") }

    init() {
        load()
    }

    var focused: Game? {
        if let id = focusedID, let g = games.first(where: { $0.id == id }) { return g }
        return games.first
    }

    // MARK: storage

    func load() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: gamesURL), let g = try? dec.decode([Game].self, from: d) { games = g }
        if let d = try? Data(contentsOf: sessionsURL), let s = try? dec.decode([PlaySession].self, from: d) { sessions = s }
        if focusedID == nil { focusedID = lastPlayedGame()?.id ?? games.first?.id }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(games) { try? d.write(to: gamesURL, options: .atomic) }
        if let d = try? enc.encode(sessions) { try? d.write(to: sessionsURL, options: .atomic) }
    }

    var exportURL: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("den-stats.json")
        struct Export: Codable { var games: [Game]; var sessions: [PlaySession] }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(Export(games: games, sessions: sessions)) { try? d.write(to: url) }
        return url
    }

    // MARK: shelf

    @discardableResult
    func add(folder: String, bundleID: String, name: String, titleID: String?, shared: Bool, lastLaunched: Date? = nil) -> Game {
        if let i = games.firstIndex(where: { $0.id == folder }) {
            games[i].isShared = shared
            if let lastLaunched { games[i].lcLastLaunched = lastLaunched }
            if games[i].titleID == nil { games[i].titleID = titleID }
            save()
            return games[i]
        }
        let g = Game(id: folder, bundleID: bundleID, name: name, titleID: titleID, isShared: shared, lcLastLaunched: lastLaunched)
        games.append(g)
        if focusedID == nil { focusedID = g.id }
        save()
        Task { await fetchInfo(for: g.id) }
        return g
    }

    func addManual(bundleID raw: String, name: String) {
        var b = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.hasSuffix(".app") { b = String(b.dropLast(4)) }
        guard !b.isEmpty else { return }
        let folder = b + ".app"
        let tid = TitleID.find(in: b)
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        add(folder: folder, bundleID: b, name: n.isEmpty ? b : n, titleID: tid, shared: false)
    }

    func remove(_ id: String) {
        games.removeAll { $0.id == id }
        if focusedID == id { focusedID = games.first?.id }
        save()
    }

    func move(_ id: String, by offset: Int) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        let j = min(max(i + offset, 0), games.count - 1)
        guard i != j else { return }
        let g = games.remove(at: i)
        games.insert(g, at: j)
        save()
    }

    func update(_ id: String, _ change: (inout Game) -> Void) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        change(&games[i])
        save()
    }

    func focus(offset: Int) {
        guard !games.isEmpty else { return }
        let i = games.firstIndex(where: { $0.id == focused?.id }) ?? 0
        let j = min(max(i + offset, 0), games.count - 1)
        guard games[j].id != focused?.id else { return }
        UISound.move.play()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { focusedID = games[j].id }
    }

    // MARK: info

    func fetchInfo(for id: String, force: Bool = false) async {
        guard let g = games.first(where: { $0.id == id }) else { return }
        if g.meta != nil && !force { return }
        fetchingIDs.insert(id)
        defer { fetchingIDs.remove(id) }
        do {
            let meta = try await GameInfoService.shared.lookup(titleID: g.titleID, name: g.name, region: region)
            if let meta {
                update(id) { $0.meta = meta }
            } else {
                lastMessage = "No details found for \(g.displayName). You can set its title ID in Details."
            }
        } catch {
            lastMessage = "Couldn't fetch game details: \(error.localizedDescription)"
        }
    }

    /// Adds a tile for every game file on the drive that names its game (romfs.id) and isn't on the shelf yet.
    /// nxnative names each game org.nxnative.<title ID> inside LiveContainer, which gives the launch link.
    func importFromDrive(_ titles: [String]) {
        let have = Set(games.compactMap { $0.titleID?.uppercased() })
        for tid in titles where !have.contains(tid) {
            let bid = "org.nxnative.\(tid.lowercased())"
            let g = add(folder: bid + ".app", bundleID: bid, name: "New game", titleID: tid, shared: false)
            update(g.id) { $0.fromDrive = true }
            lastMessage = "Found a new game on your Game Drive and added it to the shelf."
        }
    }

    func fetchAllMissing() async {
        for g in games where g.meta == nil { await fetchInfo(for: g.id) }
    }

    // MARK: shared apps from LiveContainer

    func syncShared(autoAddGames: Bool) -> [SharedApp] {
        let apps = LCBridge.sharedApps()
        for a in apps {
            if let i = games.firstIndex(where: { $0.id == a.folder }) {
                games[i].isShared = true
                games[i].lcLastLaunched = a.lastLaunched
                if games[i].titleID == nil { games[i].titleID = a.titleID }
            } else if autoAddGames && a.looksLikeGame && !a.isHidden {
                add(folder: a.folder, bundleID: a.bundleID, name: a.name, titleID: a.titleID, shared: true, lastLaunched: a.lastLaunched)
            }
        }
        save()
        return apps
    }

    /// Backs up each game's settings and puts them back into a freshly installed game.
    func restoreSettings() {
        let names = SettingsVault.sync(games)
        if !names.isEmpty {
            lastMessage = "Settings put back for \(names.joined(separator: ", "))."
        }
    }

    // MARK: launching and play tracking

    /// Starts the game in LiveContainer, unless its Game Drive file isn't ready. Returns whether it launched.
    @discardableResult
    func launch(_ game: Game) -> Bool {
        focusedID = game.id
        if GameConfig.notInstalled(game) {
            UISound.back.play()
            lastMessage = "\(game.displayName) isn't installed in LiveContainer right now. Install it again and its settings come back by themselves."
            return false
        }
        if let reason = GameDrive.current?.blockReason(for: game) {
            UISound.back.play()
            lastMessage = reason
            return false
        }
        UISound.launch.play()
        guard let url = LCBridge.launchURL(folder: game.id, scheme: lcScheme) else { return false }
        let pending = PendingLaunch(gameID: game.id, start: Date())
        if let d = try? JSONEncoder().encode(pending) { UserDefaults.standard.set(d, forKey: pendingKey) }
        UIApplication.shared.open(url, options: [:]) { [weak self] ok in
            guard !ok else { return }
            Task { @MainActor in
                UserDefaults.standard.removeObject(forKey: self?.pendingKey ?? "den.pending")
                self?.lastMessage = "LiveContainer didn't open. Is it installed, and is the right LiveContainer picked in Settings?"
            }
        }
        return true
    }

    /// Called when Den comes back to the front (or starts cold): the game session ends now.
    func closePendingSession(now: Date = Date()) {
        guard let d = UserDefaults.standard.data(forKey: pendingKey),
              let p = try? JSONDecoder().decode(PendingLaunch.self, from: d) else { return }
        UserDefaults.standard.removeObject(forKey: pendingKey)
        let stop = min(p.end ?? now, now)
        let length = stop.timeIntervalSince(p.start)
        guard length >= minSession else { return }
        let end = length > maxSession ? p.start.addingTimeInterval(maxSession) : stop
        sessions.append(PlaySession(gameID: p.gameID, start: p.start, end: end))
        save()
        let mins = Int(end.timeIntervalSince(p.start) / 60)
        if let g = games.first(where: { $0.id == p.gameID }) {
            lastMessage = "\(Stats.addressed("Welcome back")). That was \(Stats.durationText(TimeInterval(mins * 60))) of \(g.displayName)."
        }
    }

    var hasPending: Bool { UserDefaults.standard.data(forKey: pendingKey) != nil }

    // MARK: quick stats

    func sessions(for id: String) -> [PlaySession] { sessions.filter { $0.gameID == id } }
    func totalTime(_ id: String) -> TimeInterval { sessions(for: id).reduce(0) { $0 + $1.duration } }
    func lastPlayed(_ id: String) -> Date? {
        let own = sessions(for: id).map(\.end).max()
        let lc = games.first(where: { $0.id == id })?.lcLastLaunched
        switch (own, lc) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }
    func lastPlayedGame() -> Game? {
        games.max { (lastPlayed($0.id) ?? .distantPast) < (lastPlayed($1.id) ?? .distantPast) }
    }
}
