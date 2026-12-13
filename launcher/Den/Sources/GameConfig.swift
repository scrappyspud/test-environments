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
struct DenGameConfig: Equatable {
    var skipScreen = false
    var values: [String: String] = [:]
    var isEmpty: Bool { !skipScreen && values.isEmpty }
}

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
        for raw in text.components(separatedBy: .newlines) {
            let ln = raw.trimmingCharacters(in: .whitespaces)
            if ln.hasPrefix("# Den: begin") { inside = true; continue }
            if ln == end { inside = false; continue }
            guard inside, !ln.hasPrefix("#"), let eq = ln.firstIndex(of: "="), eq != ln.startIndex else { continue }
            let k = String(ln[..<eq]), v = String(ln[ln.index(after: eq)...])
            if k == "DM_LAUNCHER" { c.skipScreen = v == "0" } else { c.values[k] = v }
        }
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
        var lines: [String] = []
        if !c.isEmpty {
            lines.append(begin)
            if c.skipScreen { lines.append("DM_LAUNCHER=0") }
            for k in c.values.keys.sorted() { lines.append("\(k)=\(c.values[k]!)") }
            lines.append(end)
        }
        lines += others
        do {
            if lines.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            } else {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            }
            return nil
        } catch {
            return "Couldn't save the game's settings: \(error.localizedDescription)"
        }
    }
}
