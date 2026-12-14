import Foundation

/// Looks up game details on the device from the public titledb game list
/// (https://github.com/blawar/titledb). The list is downloaded once (about 90 MB)
/// and kept in Den's cache; only the entries for your own games are read from it.
final class GameInfoService {
    static let shared = GameInfoService()

    enum Failure: LocalizedError {
        case download(String)
        var errorDescription: String? {
            switch self { case .download(let s): return "Game list download failed (\(s))." }
        }
    }

    private let maxAge: TimeInterval = 30 * 24 * 3600
    private var cacheDir: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    func listURL(region: String) -> URL { cacheDir.appendingPathComponent("titledb-\(region).json") }

    func remoteURL(region: String) -> URL {
        URL(string: "https://raw.githubusercontent.com/blawar/titledb/master/\(region).en.json")!
    }

    func listInfo(region: String) -> (date: Date, bytes: Int)? {
        let url = listURL(region: region)
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let d = a[.modificationDate] as? Date, let n = a[.size] as? Int else { return nil }
        return (d, n)
    }

    func deleteList(region: String) {
        try? FileManager.default.removeItem(at: listURL(region: region))
    }

    /// Downloads the list if it's missing or older than 30 days (or when forced).
    func ensureList(region: String, force: Bool = false) async throws -> URL {
        let url = listURL(region: region)
        if !force, let info = listInfo(region: region), Date().timeIntervalSince(info.date) < maxAge, info.bytes > 1_000_000 {
            return url
        }
        let (tmp, response) = try await URLSession.shared.download(from: remoteURL(region: region))
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw Failure.download("HTTP \(http.statusCode)")
        }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmp, to: url)
        return url
    }

    func lookup(titleID: String?, name: String, region: String) async throws -> GameMeta? {
        let url = try await ensureList(region: region)
        return try await Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: url, options: .alwaysMapped)
            if let tid = titleID?.uppercased(), let m = Self.find(in: data, needle: "\"id\": \"\(tid)\"") { return m }
            let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return Self.find(in: data, needle: "\"name\": \"\(escaped)\"")
        }.value
    }

    /// The list is pretty-printed with 4-space indents: every game is a block that starts with a
    /// line `    "<number>": {` and ends with a line `    }`. We cut out only the blocks we need.
    static func find(in data: Data, needle: String) -> GameMeta? {
        let n = Data(needle.utf8)
        let entryStart = Data("\n    \"".utf8)
        let entryEnd = Data("\n    }".utf8)
        let brace = Data("{".utf8)
        var from = data.startIndex
        var fallback: GameMeta?
        while let hit = data.range(of: n, in: from..<data.endIndex) {
            from = hit.upperBound
            guard let s = data.range(of: entryStart, options: .backwards, in: data.startIndex..<hit.lowerBound),
                  let b = data.range(of: brace, in: s.upperBound..<hit.lowerBound),
                  let e = data.range(of: entryEnd, in: hit.upperBound..<data.endIndex) else { continue }
            let chunk = data.subdata(in: b.lowerBound..<e.upperBound)
            guard let obj = try? JSONSerialization.jsonObject(with: chunk) as? [String: Any] else { continue }
            let meta = parse(obj)
            if (obj["isDemo"] as? Bool) == true { if fallback == nil { fallback = meta }; continue }
            if meta.iconURL != nil || meta.bannerURL != nil { return meta }
            if fallback == nil { fallback = meta }
        }
        return fallback
    }

    static func parse(_ o: [String: Any]) -> GameMeta {
        func str(_ k: String) -> String? {
            guard let s = o[k] as? String, !s.isEmpty else { return nil }
            return s
        }
        var m = GameMeta()
        m.name = str("name")
        m.publisher = str("publisher")
        m.developer = str("developer")
        m.summary = str("description")
        m.intro = str("intro")
        m.releaseDate = o["releaseDate"] as? Int
        m.iconURL = str("iconUrl")
        m.bannerURL = str("bannerUrl")
        m.screenshots = (o["screenshots"] as? [String]) ?? []
        m.categories = (o["category"] as? [String]) ?? []
        m.players = o["numberOfPlayers"] as? Int
        m.ageRating = o["rating"] as? Int
        m.fetchedAt = Date()
        return m
    }

    // MARK: fallbacks for games the list doesn't know (new Switch 2 games, for example)

    /// The list first; for whatever it's missing, Nintendo's own European store search (by name, no
    /// key), then the community nlib API (by title ID). Only the game's name or title ID is sent.
    func lookupAll(titleID: String?, name: String, region: String) async throws -> GameMeta? {
        var listError: Error?
        var meta: GameMeta?
        do { meta = try await lookup(titleID: titleID, name: name, region: region) } catch { listError = error }
        if let m = meta, m.summary != nil, m.iconURL != nil, m.bannerURL != nil, !m.screenshots.isEmpty { return m }
        let store = await nintendoStore(name: name)
        let nl = await nlib(titleID: titleID)
        let merged = Self.merge([meta, store, nl].compactMap { $0 })
        if merged == nil, let listError { throw listError }
        return merged
    }

    static func merge(_ metas: [GameMeta]) -> GameMeta? {
        guard var out = metas.first else { return nil }
        for m in metas.dropFirst() {
            out.name = out.name ?? m.name
            out.publisher = out.publisher ?? m.publisher
            out.developer = out.developer ?? m.developer
            out.summary = out.summary ?? m.summary
            out.intro = out.intro ?? m.intro
            out.releaseDate = out.releaseDate ?? m.releaseDate
            out.iconURL = out.iconURL ?? m.iconURL
            out.bannerURL = out.bannerURL ?? m.bannerURL
            if out.screenshots.isEmpty { out.screenshots = m.screenshots }
            if out.categories.isEmpty { out.categories = m.categories }
            out.players = out.players ?? m.players
        }
        out.fetchedAt = Date()
        return out
    }

    private static func fold(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    private static func https(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return s.hasPrefix("//") ? "https:" + s : s
    }

    /// Nintendo's European store search (the one nintendo.com/en-gb uses). Gives the description,
    /// square icon, wide banner, publisher and date; it has no screenshots.
    func nintendoStore(name: String) async -> GameMeta? {
        let q = name.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3, q != "New game" else { return nil }
        var c = URLComponents(string: "https://searching.nintendo-europe.com/en/select")!
        c.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "fq", value: "type:GAME"),
                        URLQueryItem(name: "rows", value: "10"), URLQueryItem(name: "wt", value: "json")]
        guard let url = c.url,
              let r = try? await URLSession.shared.data(from: url),
              (r.1 as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: r.0) as? [String: Any],
              let docs = (root["response"] as? [String: Any])?["docs"] as? [[String: Any]] else { return nil }
        let want = Self.fold(q)
        func title(_ d: [String: Any]) -> String { Self.fold(d["title"] as? String ?? "") }
        // the same name, else one that contains it (or is contained in it); never just the top hit
        guard let d = docs.first(where: { title($0) == want })
                ?? docs.first(where: { d in
                    let t = title(d)
                    return !t.isEmpty && (t.contains(want) || want.contains(t))
                })
        else { return nil }
        var m = GameMeta()
        m.name = d["title"] as? String
        m.summary = d["excerpt"] as? String
        m.publisher = d["publisher"] as? String
        m.iconURL = Self.https(d["image_url_sq_s"] as? String)
        // newer (Switch 2) entries only carry the 16:9 picture
        m.bannerURL = Self.https(d["image_url_h2x1_s"] as? String)
            ?? Self.https(d["image_url_h16x9_s"] as? String)
            ?? Self.https(d["image_url"] as? String)
        m.categories = (d["pretty_game_categories_txt"] as? [String]) ?? []
        m.players = d["players_to"] as? Int
        if let iso = (d["dates_released_dts"] as? [String])?.first {
            let digits = iso.prefix(10).replacingOccurrences(of: "-", with: "")
            m.releaseDate = Int(digits)
        }
        // The search result has only a one-line blurb and no screenshots; the game's store page has both.
        if let path = d["url"] as? String, path.hasPrefix("/"),
           let page = await storePage(URL(string: "https://www.nintendo.com" + path), title: d["title"] as? String ?? q) {
            if let text = page.text {
                m.intro = m.summary
                m.summary = text
            }
            if !page.shots.isEmpty { m.screenshots = page.shots }
            if m.bannerURL == nil { m.bannerURL = page.hero }
        }
        m.fetchedAt = Date()
        return m
    }

    /// Reads a nintendo.com game page: its description paragraphs, its pictures and its hero image.
    private func storePage(_ url: URL?, title: String) async -> (text: String?, shots: [String], hero: String?)? {
        guard let url, let r = try? await URLSession.shared.data(from: url),
              (r.1 as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: r.0, encoding: .utf8) else { return nil }
        let ns = html as NSString
        func matches(_ pattern: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
            else { return [] }
            return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).map {
                ns.substring(with: $0.range(at: $0.numberOfRanges > 1 ? 1 : 0))
            }
        }
        // pictures: the game's own assets, without icons, character cut-outs, logos or site chrome
        var seen = Set<String>(), shots: [String] = [], hero: String?
        for raw in matches(#"((?:https://www\.nintendo\.com)?/eu/media/images/assets/[^"'\s,)?]+?\.(?:jpg|jpeg|png|webp))"#) {
            let full = raw.hasPrefix("/") ? "https://www.nintendo.com" + raw : raw
            let file = (full as NSString).lastPathComponent.lowercased()
            if file.hasPrefix("16x9_") { hero = hero ?? full; continue }
            let skip = ["icon_", "character_", "logo", "packshot", "boxart", "pegi", "gameshare", "amiibo"]
            if skip.contains(where: { file.contains($0) }) { continue }
            if seen.insert(file).inserted { shots.append(full) }
        }
        // description: the page's real paragraphs, not its menus, prices or legal lines
        let junk = ["cookie", "©", "{{", "nintendo account", "pegi", "price", "my nintendo", "sign in",
                    "terms", "privacy", "newsletter", "javascript"]
        let paras = matches(#"<p[^>]*>(.*?)</p>"#).compactMap { p -> String? in
            var t = p.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            for (e, c) in [("&amp;", "&"), ("&nbsp;", " "), ("&#39;", "'"), ("&rsquo;", "\u{2019}"),
                           ("&lsquo;", "\u{2018}"), ("&quot;", "\""), ("&ndash;", "\u{2013}"),
                           ("&mdash;", "\u{2014}"), ("&eacute;", "\u{00E9}"), ("&hellip;", "\u{2026}")] {
                t = t.replacingOccurrences(of: e, with: c)
            }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            let low = t.lowercased()
            guard t.count >= 40, !junk.contains(where: { low.contains($0) }) else { return nil }
            return t
        }
        var unique: [String] = []
        for p in paras where !unique.contains(p) { unique.append(p) }
        // The page also carries other games' blurbs and social posts. The game's own description
        // starts at the first paragraph that names the game; take the run of paragraphs from there,
        // skipping anything that looks like a post (handles, hashtags, links).
        let want = Self.fold(title)
        var text = ""
        if !want.isEmpty, let start = unique.firstIndex(where: { Self.fold($0).contains(want) }) {
            let own = unique[start...].filter { p in !["@", "#", "http", "www."].contains(where: { p.contains($0) }) }
            text = own.prefix(6).joined(separator: "\n\n")
        }
        return (text.isEmpty ? nil : text, Array(shots.prefix(10)), hero)
    }

    /// nlib (api.nlib.cc), a free community game list looked up by title ID: description, icon,
    /// banner and screenshots.
    func nlib(titleID: String?) async -> GameMeta? {
        guard let tid = titleID?.uppercased(), tid.count == 16,
              let url = URL(string: "https://api.nlib.cc/nx/\(tid)?lang=en"),
              let r = try? await URLSession.shared.data(from: url),
              (r.1 as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: r.0) as? [String: Any] else { return nil }
        func str(_ k: String) -> String? { (o[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        var m = GameMeta()
        m.name = str("name")
        m.publisher = str("publisher")
        m.developer = str("developer")
        m.summary = str("description")
        m.intro = str("intro")
        if let r = str("releaseDate") { m.releaseDate = Int(r.prefix(10).replacingOccurrences(of: "-", with: "")) }
        m.iconURL = str("icon")
        m.bannerURL = str("banner")
        m.screenshots = ((o["screens"] as? [String: Any])?["screenshots"] as? [String]) ?? []
        m.categories = (o["category"] as? [String]) ?? []
        m.players = o["numberOfPlayers"] as? Int
        m.fetchedAt = Date()
        return (m.name != nil || m.iconURL != nil) ? m : nil
    }
}
