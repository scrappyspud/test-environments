import SwiftUI
import UIKit

/// Shared games keep their files where the Files app can't look, so Den copies their logs into its
/// own folder (Files > On My iPad > Den > Logs > <game>) each time it opens. Copies only; Den never
/// changes the game's files, and saves aren't copied.
@MainActor
enum LogMirror {
    static let names = ["log.txt", "log.prev.txt"]

    static var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs", isDirectory: true)
    }

    static func folder(for g: Game) -> URL {
        let safe = g.displayName.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        return root.appendingPathComponent(safe.isEmpty ? g.id : safe, isDirectory: true)
    }

    /// Copies logs that changed since the last copy.
    static func sync(_ games: [Game]) {
        let fm = FileManager.default
        for g in games {
            guard let docs = GameConfig.dataFolder(g)?.appendingPathComponent("Documents") else { continue }
            let dest = folder(for: g)
            for n in names {
                let src = docs.appendingPathComponent(n)
                guard let sm = (try? src.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { continue }
                let dst = dest.appendingPathComponent(n)
                let dm = (try? dst.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let dm, dm >= sm { continue }
                try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
                try? fm.removeItem(at: dst)
                if (try? fm.copyItem(at: src, to: dst)) != nil {
                    try? fm.setAttributes([.modificationDate: sm], ofItemAtPath: dst.path)
                }
            }
        }
    }

    /// A fresh copy of the game's latest log, ready to share; nil when the game has none yet.
    static func latest(_ g: Game) -> URL? {
        sync([g])
        let f = folder(for: g).appendingPathComponent("log.txt")
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
