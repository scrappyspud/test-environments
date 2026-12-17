import Foundation

/// Art and details for App Store games, from Apple's public lookup and search service
/// (itunes.apple.com, no key). Only the game's store number or name is sent.
enum AppStoreInfo {
    /// The store number from an App Store link (".../id123456789"), or a bare number.
    static func storeID(from link: String) -> String? {
        let s = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty, s.allSatisfy(\.isNumber) { return s }
        guard let r = s.range(of: #"id([0-9]{6,})"#, options: .regularExpression) else { return nil }
        return String(s[r].dropFirst(2))
    }

    /// Store country: the iPad's own region (where the game was bought), else the UK store.
    static var country: String {
        (Locale.current.region?.identifier ?? "GB").lowercased()
    }

    static func lookup(storeID: String?, name: String) async -> (meta: GameMeta?, storeID: String?) {
        var items: [[String: Any]] = []
        if let sid = storeID {
            items = await fetch("https://itunes.apple.com/lookup", ["id": sid, "country": country])
            if items.isEmpty { items = await fetch("https://itunes.apple.com/lookup", ["id": sid, "country": "us"]) }
        } else {
            let found = await fetch("https://itunes.apple.com/search",
                                    ["term": name, "entity": "software", "country": country, "limit": "15"])
            // the same name, else one that contains it; never just the top hit
            let want = fold(name)
            if let hit = found.first(where: { fold($0["trackName"] as? String ?? "") == want })
                ?? found.first(where: { let t = fold($0["trackName"] as? String ?? ""); return !t.isEmpty && (t.contains(want) || want.contains(t)) }) {
                items = [hit]
            }
        }
        guard let o = items.first else { return (nil, storeID) }
        return (parse(o), (o["trackId"] as? Int).map(String.init) ?? storeID)
    }

    static func parse(_ o: [String: Any]) -> GameMeta {
        func str(_ k: String) -> String? { (o[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        var m = GameMeta()
        m.name = str("trackName")
        m.publisher = str("sellerName") ?? str("artistName")
        m.developer = str("artistName")
        m.summary = str("description")
        if let r = str("releaseDate") { m.releaseDate = Int(r.prefix(10).replacingOccurrences(of: "-", with: "")) }
        // the 512 px icon; Apple's picture service makes a bigger one from the same address
        m.iconURL = str("artworkUrl512").map { $0.replacingOccurrences(of: "512x512bb", with: "1024x1024bb") }
        let ipad = (o["ipadScreenshotUrls"] as? [String]) ?? []
        let phone = (o["screenshotUrls"] as? [String]) ?? []
        m.screenshots = Array((ipad.isEmpty ? phone : ipad).prefix(10))
        m.categories = ((o["genres"] as? [String]) ?? []).filter { $0 != "Games" }
        m.fetchedAt = Date()
        return m
    }

    private static func fetch(_ base: String, _ query: [String: String]) async -> [[String: Any]] {
        guard var c = URLComponents(string: base) else { return [] }
        c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = c.url,
              let r = try? await URLSession.shared.data(from: url),
              (r.1 as? HTTPURLResponse)?.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: r.0) as? [String: Any],
              let results = root["results"] as? [[String: Any]] else { return [] }
        return results
    }

    private static func fold(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }
}
