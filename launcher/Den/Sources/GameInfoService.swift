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
}
