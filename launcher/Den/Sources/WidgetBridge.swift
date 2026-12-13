import UIKit
import WidgetKit

/// Keeps the Home Screen widget's snapshot up to date. Runs only when Den is open or just being
/// left, and asks the widget to redraw only when something it shows changed.
@MainActor
enum WidgetBridge {
    private static var lastKey = ""

    static func update(_ library: Library, attention: Int) {
        let recent = library.games
            .sorted { (library.lastPlayed($0.id) ?? $0.addedAt) > (library.lastPlayed($1.id) ?? $1.addedAt) }
            .prefix(7)
        let total = library.sessions.reduce(0) { $0 + $1.duration }
        Task {
            guard let folder = WidgetSnapshot.folder() else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var games: [WidgetGame] = []
            var keep = Set<String>([WidgetSnapshot.fileName])
            for (i, g) in recent.enumerated() {
                // the first game gets its wide art; the rest only need a small square
                let art = i == 0 ? await picture(g.heroURL, width: 1000, in: folder) : nil
                let icon = await picture(g.meta?.iconURL, width: 220, in: folder)
                if let art { keep.insert(art) }
                if let icon { keep.insert(icon) }
                games.append(WidgetGame(id: g.id, name: g.displayName, art: art, icon: icon,
                                        seconds: library.totalTime(g.id), lastPlayed: library.lastPlayed(g.id)))
            }
            // tidy pictures of games that left the widget
            for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(f) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
            }
            let key = games.map { "\($0.id)|\($0.name)|\($0.art ?? "")|\($0.icon ?? "")|\(Int($0.seconds / 60))" }.joined(separator: ";") + "#\(Int(total / 60))#\(attention)"
            guard key != lastKey else { return }
            lastKey = key
            WidgetSnapshot(games: games, totalSeconds: total, attention: attention).save()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// A downsized JPEG of a cached picture, written once and reused.
    private static func picture(_ urlString: String?, width: CGFloat, in folder: URL) async -> String? {
        guard let s = urlString, let url = URL(string: s) else { return nil }
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        let name = "\(String(h, radix: 16))-\(Int(width)).jpg"
        let file = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { return name }
        guard let img = await ImageCache.load(url) else { return nil }
        let scale = min(1, width / max(img.size.width, 1))
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.8) else { return nil }
        try? data.write(to: file, options: .atomic)
        return name
    }
}
