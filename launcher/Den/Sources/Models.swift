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
    /// Pinned games always sit first on the shelf.
    var pinned: Bool?
    /// A picture you picked for games the online list doesn't know (file name in Documents/Art).
    var customArt: String?
    /// App Store games (native apps, not in LiveContainer): the Shortcuts shortcut that opens the game.
    var shortcut: String?
    /// App Store games: the app's store number (from its App Store link), for art and details.
    var storeID: String?
    /// Link tiles: where art and details come from ("appstore", "psp" or "other"; nil = App Store).
    var infoKind: String?

    var linkKind: OtherGameInfo.Kind { infoKind.flatMap(OtherGameInfo.Kind.init(rawValue:)) ?? .appStore }

    /// A native app from the App Store, opened through a shortcut instead of LiveContainer.
    var isStoreApp: Bool { shortcut != nil }

    var customArtURL: String? {
        guard let f = customArt else { return nil }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Art/\(f)").absoluteString
    }

    var displayName: String { customName ?? meta?.name ?? name }

    /// The main picture: the store banner, else the first screenshot.
    var heroURL: String? { customArtURL ?? meta?.bannerURL ?? meta?.screenshots.first }

    /// The home screen's slideshow: the banner first, then the screenshots.
    var heroSlides: [String] {
        var out: [String] = []
        if let c = customArtURL { out.append(c) }
        guard let m = meta else { return out }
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

    /// How the shelf is ordered: recent, played, az or custom (the order you moved them into).
    @Published var sortMode: String = UserDefaults.standard.string(forKey: "den.sort") ?? "recent" {
        didSet { UserDefaults.standard.set(sortMode, forKey: "den.sort") }
    }
    struct SortMode: Hashable { let id: String; let label: String }
    static let sortModes: [SortMode] = [SortMode(id: "recent", label: "Recent"), SortMode(id: "played", label: "Most played"),
                                        SortMode(id: "az", label: "A to Z"), SortMode(id: "custom", label: "Your order")]
    var sortLabel: String { Library.sortModes.first { $0.id == sortMode }?.label ?? "Recent" }

    /// The shelf as shown: pinned games first, then the chosen order.
    var shelf: [Game] {
        let ordered: [Game]
        switch sortMode {
        case "played": ordered = games.sorted { totalTime($0.id) > totalTime($1.id) }
        case "az": ordered = games.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case "custom": ordered = games
        default: ordered = games.sorted { (lastPlayed($0.id) ?? $0.addedAt) > (lastPlayed($1.id) ?? $1.addedAt) }
        }
        return ordered.filter { $0.pinned == true } + ordered.filter { $0.pinned != true }
    }

    func cycleSort() {
        let ids = Library.sortModes.map(\.id)
        sortMode = ids[((ids.firstIndex(of: sortMode) ?? 0) + 1) % ids.count]
        lastMessage = "Shelf sorted by \(sortLabel)"
    }

    func togglePin(_ id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        games[i].pinned = games[i].pinned == true ? nil : true
        save()
        lastMessage = games[i].pinned == true ? "Pinned \(games[i].displayName)" : "Unpinned \(games[i].displayName)"
    }

    /// The last session's end, per game, when it wasn't a normal quit (nxnative's session log).
    @Published var crashNotes: [String: SessionEvents.Ending] = [:]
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
        return shelf.first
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

    /// Adds an App Store game. It opens through a shortcut (one "Open App" action) and has no
    /// LiveContainer folder, so its id is "appstore.<number or name>".
    func addStoreApp(name raw: String, shortcut rawShortcut: String, storeLink: String, kind: OtherGameInfo.Kind = .appStore) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortcut = rawShortcut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !shortcut.isEmpty else { return }
        let sid = kind == .appStore ? AppStoreInfo.storeID(from: storeLink) : nil
        let slug = name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        let id = "appstore." + (sid ?? (slug.isEmpty ? UUID().uuidString : slug))
        if let i = games.firstIndex(where: { $0.id == id }) {
            games[i].shortcut = shortcut
            games[i].customName = name
            games[i].infoKind = kind.rawValue
            save()
            return
        }
        var g = Game(id: id, bundleID: "", name: name, titleID: nil)
        g.shortcut = shortcut
        g.storeID = sid
        g.infoKind = kind.rawValue
        g.needsDrive = false
        games.append(g)
        focusedID = g.id
        save()
        Task { await fetchInfo(for: g.id) }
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
        let list = shelf
        guard !list.isEmpty else { return }
        let i = list.firstIndex(where: { $0.id == focused?.id }) ?? 0
        let j = min(max(i + offset, 0), list.count - 1)
        guard list[j].id != focused?.id else { return }
        UISound.move.play()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { focusedID = list[j].id }
    }

    // MARK: info

    func fetchInfo(for id: String, force: Bool = false) async {
        guard let g = games.first(where: { $0.id == id }) else { return }
        if g.meta != nil && !force { return }
        fetchingIDs.insert(id)
        defer { fetchingIDs.remove(id) }
        if g.isStoreApp && g.linkKind != .appStore {
            if let meta = await OtherGameInfo.lookup(name: g.customName ?? g.name, kind: g.linkKind) {
                update(id) { $0.meta = meta }
            } else {
                lastMessage = "No details found for \(g.displayName). Check its name in Details (the game's full English title works best), or choose art from Photos."
            }
            return
        }
        if g.isStoreApp {
            let found = await AppStoreInfo.lookup(storeID: g.storeID, name: g.customName ?? g.name)
            // the App Store has the icon and screenshots; Nintendo's store adds a wide banner when the game is on Switch too
            var switchSide: GameMeta?
            if found.meta?.bannerURL == nil { switchSide = await GameInfoService.shared.nintendoStore(name: g.customName ?? g.name) }
            var banner = GameMeta()
            banner.bannerURL = switchSide?.bannerURL
            if let meta = GameInfoService.merge([found.meta, banner].compactMap { $0 }), found.meta != nil {
                update(id) {
                    $0.meta = meta
                    if $0.storeID == nil { $0.storeID = found.storeID }
                }
            } else {
                lastMessage = "No App Store details found for \(g.displayName). Check its name, or paste its App Store link in Details."
            }
            return
        }
        do {
            let meta = try await GameInfoService.shared.lookupAll(titleID: g.titleID, name: g.customName ?? g.name, region: region)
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
        crashNotes = SessionEvents.lastEndings(games)
        LogMirror.sync(games)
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
        if game.isStoreApp { return launchStoreApp(game) }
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

    /// Link tiles: a link (such as an emulator's deep link) opens straight away; a shortcut name is run
    /// through Shortcuts (one "Open App" action that opens the game).
    private func launchStoreApp(_ game: Game) -> Bool {
        guard let name = game.shortcut else { return false }
        let url: URL?
        if name.contains("://") {
            url = URL(string: name) ?? URL(string: name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        } else {
            var c = URLComponents()
            c.scheme = "shortcuts"
            c.host = "run-shortcut"
            c.queryItems = [URLQueryItem(name: "name", value: name)]
            url = c.url
        }
        guard let url else {
            lastMessage = "That link doesn't look right. Check it in \(game.displayName)'s Details."
            return false
        }
        let pending = PendingLaunch(gameID: game.id, start: Date())
        if let d = try? JSONEncoder().encode(pending) { UserDefaults.standard.set(d, forKey: pendingKey) }
        UIApplication.shared.open(url, options: [:]) { [weak self] ok in
            guard !ok else { return }
            Task { @MainActor in
                UserDefaults.standard.removeObject(forKey: self?.pendingKey ?? "den.pending")
                self?.lastMessage = name.contains("://")
                    ? "Nothing opened that link. Is its app installed? Check the link in \(game.displayName)'s Details."
                    : "Shortcuts didn't open. Check the shortcut name in \(game.displayName)'s Details."
            }
        }
        return true
    }

    /// Called when Den comes back to the front (or starts cold): the game session ends now.
    func closePendingSession(now: Date = Date()) {
        // sessions the "Start play session" action finished while Den was closed
        let queued = AutoStop.takeQueued().filter { $0.duration >= minSession }
        if !queued.isEmpty {
            sessions += queued.map { s in
                var s = s
                if s.duration > maxSession { s.end = s.start.addingTimeInterval(maxSession) }
                return s
            }
            save()
        }
        guard let d = UserDefaults.standard.data(forKey: pendingKey),
              let p = try? JSONDecoder().decode(PendingLaunch.self, from: d) else { return }
        // a game started a moment ago (Den is still handing over to LiveContainer): not over yet
        if p.end == nil && now.timeIntervalSince(p.start) < 8 { return }
        UserDefaults.standard.removeObject(forKey: pendingKey)
        focusedID = p.gameID   // back on the game you just played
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
