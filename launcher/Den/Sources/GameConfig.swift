import Foundation

/// One row of an nxnative game's own settings screen, read from the game's dm/launcher.json
/// (the same file nxnative's pre-launch screen draws itself from).
struct NXSetting: Decodable, Identifiable {
    let env, kind, label, note, def: String
    let section: String?
    let needs: String?
    let options: [[String]]?
    let min, max, step: Double?
    let on, off: String?
    var id: String { env }
    var sectionTitle: String { section ?? "Game" }
    var onValue: String { on ?? "1" }
    var offValue: String { off ?? "0" }
    enum CodingKeys: String, CodingKey { case env, kind, label, note, def = "default", section, needs, options, min, max, step, on, off }

    func isDefault(_ v: String) -> Bool {
        kind == "range" ? abs((Double(v) ?? .nan) - (Double(def) ?? .nan)) < 1e-6 : v == def
    }

    func display(_ v: String) -> String {
        switch kind {
        case "toggle": return v == onValue ? "On" : "Off"
        case "range": return Double(v).map { "\(Int(($0 * 100).rounded())) %" } ?? v
        default: return options?.first { $0.first == v }.flatMap { $0.count > 1 ? $0[1] : $0[0] } ?? v
        }
    }

    /// The next value one step left (-1) or right (+1): choices and toggles wrap, ranges stop at the ends.
    func stepped(_ v: String, by d: Int) -> String {
        switch kind {
        case "toggle": return v == onValue ? offValue : onValue
        case "range":
            let lo = min ?? 0, hi = max ?? 1, st = step ?? 0.05
            let n = Swift.min(Swift.max((Double(v) ?? Double(def) ?? lo) + Double(d) * st, lo), hi)
            return String(format: "%.2f", n)
        default:
            let vals = (options ?? []).compactMap(\.first)
            guard !vals.isEmpty else { return v }
            let i = vals.firstIndex(of: v) ?? 0
            return vals[(i + d + vals.count) % vals.count]
        }
    }
}

private struct NXSettingsFile: Decodable { let settings: [NXSetting] }

/// Den's part of a game's Documents/env.txt. nxnative reads that file at start: DM_LAUNCHER=0 skips
/// its settings screen, and any setting written there wins over the choice saved in the game
/// (and shows as fixed in nxnative's own screen). Den only touches the lines between its markers.
struct DenGameConfig: Equatable, Codable {
    var skipScreen = false
    var values: [String: String] = [:]
    /// The game's own env.txt lines outside Den's block, kept as written. nil = leave the file's as they are.
    var extra: String? = nil
    var isEmpty: Bool {
        !skipScreen && values.isEmpty && (extra ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

@MainActor
enum GameConfig {
    static let begin = "# Den: begin. These lines are set from Den; change them there."
    static let end = "# Den: end"

    /// The game's bundle in LiveContainer's shared apps (only shared apps are reachable).
    static func appFolder(_ game: Game) -> URL? {
        guard let f = LCBridge.sharedAppsFolder?.appendingPathComponent(game.id),
              FileManager.default.fileExists(atPath: f.path) else { return nil }
        return f
    }

    static func isReachable(_ game: Game) -> Bool { dataFolder(game) != nil }

    static let notInstalledText = "Not installed in LiveContainer"

    /// The last failed save of a game's settings, for the attention list.
    static var lastErrors: [String: String] = [:]

    /// Whether the game's env.txt already turns on the session log Den reads.
    static func hasEvents(_ game: Game) -> Bool {
        guard let u = dataFolder(game)?.appendingPathComponent("Documents/env.txt"),
              let t = try? String(contentsOf: u, encoding: .utf8) else { return false }
        return t.contains("DM_EVENTS=\(SessionEvents.fileName)")
    }

    /// A game Den has seen as a shared app whose bundle is gone now (deleted from LiveContainer).
    /// Games that were never shared can't be checked, so they never count as missing.
    static func notInstalled(_ game: Game) -> Bool {
        guard game.isShared, let apps = LCBridge.sharedAppsFolder,
              FileManager.default.fileExists(atPath: apps.path) else { return false }
        return appFolder(game) == nil
    }

    /// The game's own UserDefaults inside LiveContainer, where nxnative keeps the choices made on its screen.
    static func prefsURL(_ game: Game) -> URL? {
        dataFolder(game)?.appendingPathComponent("Library/Preferences/\(game.bundleID).plist")
    }

    /// The game's data folder: LiveContainer/Data/Application/<LCDataUUID> in the shared app group.
    static func dataFolder(_ game: Game) -> URL? {
        guard let app = appFolder(game),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("LCAppInfo.plist")) as? [String: Any],
              let uuid = info["LCDataUUID"] as? String, !uuid.isEmpty,
              let lc = LCBridge.lcFolder else { return nil }
        return lc.appendingPathComponent("Data/Application/\(uuid)")
    }

    static func settings(_ game: Game) -> [NXSetting]? {
        guard let app = appFolder(game),
              let d = try? Data(contentsOf: app.appendingPathComponent("dm/launcher.json")) else { return nil }
        return (try? JSONDecoder().decode(NXSettingsFile.self, from: d))?.settings
    }

    private static func envURL(_ game: Game) -> URL? {
        dataFolder(game)?.appendingPathComponent("Documents/env.txt")
    }

    static func read(_ game: Game) -> DenGameConfig {
        guard let url = envURL(game), let text = try? String(contentsOf: url, encoding: .utf8) else { return DenGameConfig() }
        var c = DenGameConfig()
        var inside = false
        var others: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let ln = raw.trimmingCharacters(in: .whitespaces)
            if ln.hasPrefix("# Den: begin") { inside = true; continue }
            if ln == end { inside = false; continue }
            if !inside { others.append(raw) }
            guard inside, !ln.hasPrefix("#"), let eq = ln.firstIndex(of: "="), eq != ln.startIndex else { continue }
            let k = String(ln[..<eq]), v = String(ln[ln.index(after: eq)...])
            if k == "DM_LAUNCHER" { c.skipScreen = v == "0" }
            else if k == "DM_EVENTS" { continue }
            else { c.values[k] = v }
        }
        while others.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { others.removeLast() }
        c.extra = others.joined(separator: "\n")
        return c
    }

    /// Writes Den's block at the top of env.txt (the first line for a key wins) and keeps every other line.
    static func write(_ c: DenGameConfig, for game: Game) -> String? {
        guard let url = envURL(game) else { return "This game isn't a shared app in LiveContainer, so Den can't reach its folder." }
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        var others: [String] = []
        var inside = false
        for raw in old.components(separatedBy: .newlines) {
            let ln = raw.trimmingCharacters(in: .whitespaces)
            if ln.hasPrefix("# Den: begin") { inside = true; continue }
            if ln == end { inside = false; continue }
            if !inside { others.append(raw) }
        }
        while others.last?.isEmpty == true { others.removeLast() }
        if let extra = c.extra {   // the lines as edited in Den
            others = extra.components(separatedBy: .newlines)
            while others.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { others.removeLast() }
        }
        var lines: [String] = [begin]
        if c.skipScreen { lines.append("DM_LAUNCHER=0") }
        for k in c.values.keys.sorted() { lines.append("\(k)=\(c.values[k]!)") }
        // nxnative's session log: two short lines per session (start and end), so Den can tell you when a game crashed.
        lines.append("DM_EVENTS=\(SessionEvents.fileName)")
        lines.append(end)
        lines += others
        SettingsVault.record(game, config: c)
        do {
            if lines.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            }
            lastErrors[game.id] = nil
            return nil
        } catch {
            let msg = "Couldn't save the game's settings: \(error.localizedDescription)"
            lastErrors[game.id] = msg
            return msg
        }
    }
}


/// Why Play is locked for a game right now, or nil when it can start.
@MainActor
func playLock(_ g: Game, _ drive: GameDrive) -> String? {
    if GameConfig.notInstalled(g) { return GameConfig.notInstalledText }
    let r = drive.readiness(for: g)
    return r.blocks ? r.label : nil
}

/// Den's copy of every game's settings: what was set in Den, plus the choices made on nxnative's
/// own screen. It lives in Den's Documents and, when a cloud saves folder is picked, also in
/// that folder, so a reinstalled game (or a reinstalled Den) gets everything back.
struct StoredGameSettings: Codable, Equatable {
    var den = DenGameConfig()
    var nxChoices: [String: String] = [:]
    var updated = Date()
}

@MainActor
enum SettingsVault {
    /// Games whose settings couldn't be put back on the last try (for the attention list).
    static var failedRestores: Set<String> = []

    static let fileName = "Den game settings.json"
    private static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("den-game-settings.json")
    }

    static func load() -> [String: StoredGameSettings] {
        guard let d = try? Data(contentsOf: url) else { return [:] }
        return (try? decoder.decode([String: StoredGameSettings].self, from: d)) ?? [:]
    }

    private static func save(_ all: [String: StoredGameSettings]) {
        guard let d = try? encoder.encode(all) else { return }
        try? d.write(to: url, options: .atomic)
        CloudSaves.shared.writeBackup(d)
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }
    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }

    static func record(_ game: Game, config: DenGameConfig) {
        var all = load()
        var s = all[game.id] ?? StoredGameSettings()
        guard s.den != config else { return }
        s.den = config; s.updated = Date()
        all[game.id] = s
        save(all)
    }

    /// The nxnative choices saved in the game ("launcher.<VAR>" keys).
    private static func nxChoices(_ game: Game) -> [String: String]? {
        guard let u = GameConfig.prefsURL(game),
              let dict = NSDictionary(contentsOf: u) as? [String: Any] else { return nil }
        var out: [String: String] = [:]
        for (k, v) in dict where k.hasPrefix("launcher.DM_") { if let s = v as? String { out[String(k.dropFirst(9))] = s } }
        return out
    }

    /// Runs when Den comes to the front: merges the cloud copy, backs up what changed in each
    /// installed game, and puts settings back into a game that lost them (a fresh install).
    /// Returns the names of games whose settings were put back.
    static func sync(_ games: [Game]) -> [String] {
        var all = load()
        var changed = false
        if let d = CloudSaves.shared.readBackup(),
           let remote = try? decoder.decode([String: StoredGameSettings].self, from: d) {
            for (k, r) in remote where (all[k]?.updated ?? .distantPast) < r.updated { all[k] = r; changed = true }
        }
        var restored: [String] = []
        failedRestores = []
        for g in games where GameConfig.isReachable(g) {
            var s = all[g.id] ?? StoredGameSettings()
            // Den's own settings: written back when the game's env.txt no longer has them.
            let onDisk = GameConfig.read(g)
            var putBack = false
            if onDisk.isEmpty && !s.den.isEmpty {
                if GameConfig.write(s.den, for: g) == nil { putBack = true }
                else { failedRestores.insert(g.id) }
            } else if !GameConfig.hasEvents(g) {
                _ = GameConfig.write(onDisk, for: g)   // turns on the session log, keeps everything else
            }
            // nxnative's choices: copied while the game has them; put back only into a game with no saved preferences at all.
            if let now = nxChoices(g) {
                if now != s.nxChoices { s.nxChoices = now; s.updated = Date(); all[g.id] = s; changed = true }
            } else if !s.nxChoices.isEmpty, let u = GameConfig.prefsURL(g) {
                var dict: [String: Any] = [:]
                for (k, v) in s.nxChoices { dict["launcher." + k] = v }
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (dict as NSDictionary).write(to: u, atomically: true) { putBack = true }
            }
            if putBack { restored.append(g.displayName) }
        }
        if changed { save(all) }
        return restored
    }
}
