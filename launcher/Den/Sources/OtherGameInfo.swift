import Foundation

/// Art and details for games that aren't from the App Store or Nintendo's list (PSP games in PPSSPP, and others).
/// Pictures come from libretro's free thumbnail library on GitHub; the description from Wikipedia.
/// Only the game's name is sent.
enum OtherGameInfo {
    /// Where a link tile's details come from.
    enum Kind: String, CaseIterable, Identifiable {
        case appStore = "appstore", psp, other
        var id: String { rawValue }
        var label: String {
            switch self {
            case .appStore: return "App Store game"
            case .psp: return "PSP game (PPSSPP)"
            case .other: return "Other"
            }
        }
    }

    static func lookup(name: String, kind: Kind) async -> GameMeta? {
        let wiki = await wikipedia(name: name, hint: kind == .psp ? "PlayStation Portable video game" : "video game")
        var art: GameMeta?
        if kind == .psp { art = await libretro(name: name, repo: "Sony_-_PlayStation_Portable") }
        var out = GameInfoService.merge([art, wiki].compactMap { $0 })
        if out != nil, out?.name == nil { out?.name = name }
        return out
    }

    // MARK: libretro thumbnails

    private static let ua = "Den/0.4 (personal game launcher on iPad)"

    /// The repo's file list, kept a week in Den's cache (one GitHub call, no key).
    private static func fileList(repo: String) async -> [String] {
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("libretro-\(repo).json")
        if let a = try? FileManager.default.attributesOfItem(atPath: cache.path), let d = a[.modificationDate] as? Date,
           Date().timeIntervalSince(d) < 7 * 24 * 3600,
           let data = try? Data(contentsOf: cache), let list = try? JSONDecoder().decode([String].self, from: data) {
            return list
        }
        guard let url = URL(string: "https://api.github.com/repos/libretro-thumbnails/\(repo)/git/trees/HEAD?recursive=1") else { return [] }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        guard let r = try? await URLSession.shared.data(for: req),
              (r.1 as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: r.0) as? [String: Any],
              let tree = root["tree"] as? [[String: Any]] else { return [] }
        let list = tree.compactMap { $0["path"] as? String }.filter { $0.hasSuffix(".png") }
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: cache, options: .atomic) }
        return list
    }

    /// "Game Name (USA) (v1.01)" → "gamename"
    private static func baseName(_ file: String) -> String {
        var s = (file as NSString).lastPathComponent
        if s.hasSuffix(".png") { s = String(s.dropLast(4)) }
        if let p = s.firstIndex(of: "(") { s = String(s[..<p]) }
        return fold(s)
    }

    static func libretro(name: String, repo: String) async -> GameMeta? {
        let want = fold(name)
        guard want.count >= 2 else { return nil }
        let files = await fileList(repo: repo)
        guard !files.isEmpty else { return nil }
        // the same name; English releases first
        func best(_ folder: String) -> String? {
            let skip = ["(Beta", "(Demo", "(Promo", "(Proto", "(Sample"]
            let hits = files.filter { f in f.hasPrefix(folder + "/") && baseName(f) == want && !skip.contains(where: { f.contains($0) }) }
            for region in ["(USA)", "(Europe)", "(World)", "(UK)"] {
                if let h = hits.first(where: { $0.contains(region) }) { return h }
            }
            return hits.first
        }
        func raw(_ path: String?) -> String? {
            guard let path, let enc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
            return "https://raw.githubusercontent.com/libretro-thumbnails/\(repo)/HEAD/\(enc)"
        }
        let box = raw(best("Named_Boxarts")), title = raw(best("Named_Titles")), snap = raw(best("Named_Snaps"))
        guard box != nil || title != nil || snap != nil else { return nil }
        var m = GameMeta()
        m.iconURL = box ?? title
        m.bannerURL = title ?? snap
        m.screenshots = [snap, title].compactMap { $0 }
        m.fetchedAt = Date()
        return m
    }

    // MARK: Wikipedia

    static func wikipedia(name: String, hint: String) async -> GameMeta? {
        let want = fold(name)
        guard want.count >= 2,
              let found = await wikiGet(["action": "query", "list": "search", "srsearch": "\(name) \(hint)", "srlimit": "8"]),
              let results = (found["query"] as? [String: Any])?["search"] as? [[String: Any]] else { return nil }
        // a page named after the game ("Name" or "Name (video game)"); never just the top hit
        let titles = results.compactMap { $0["title"] as? String }
        guard let title = titles.first(where: { baseName($0) == want })
                ?? titles.first(where: { let t = fold($0); return t.hasPrefix(want) && t.count <= want.count + 12 })
        else { return nil }
        guard let page = await wikiGet(["action": "query", "prop": "extracts|pageimages", "exintro": "1", "explaintext": "1",
                                        "piprop": "original", "redirects": "1", "titles": title]),
              let pages = (page["query"] as? [String: Any])?["pages"] as? [String: Any],
              let p = pages.values.first as? [String: Any] else { return nil }
        var m = GameMeta()
        m.name = name
        if let text = (p["extract"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            m.summary = text
        }
        if let img = (p["original"] as? [String: Any])?["source"] as? String { m.iconURL = img }
        m.fetchedAt = Date()
        return m.summary == nil ? nil : m
    }

    private static func wikiGet(_ query: [String: String]) async -> [String: Any]? {
        guard var c = URLComponents(string: "https://en.wikipedia.org/w/api.php") else { return nil }
        c.queryItems = (query.merging(["format": "json", "formatversion": "1"]) { a, _ in a })
            .sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        guard let r = try? await URLSession.shared.data(for: req),
              (r.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: r.0) as? [String: Any]
    }

    private static func fold(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
}
