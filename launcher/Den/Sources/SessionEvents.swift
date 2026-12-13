import Foundation

/// Reads nxnative's session log (DM_EVENTS, docs/frontends.md): one JSON line when a game starts and
/// one when it ends, written straight to an open file. No timers, nothing per frame, so it costs no
/// battery. Den only looks at how the last session ended.
enum SessionEvents {
    static let fileName = "den-events.jsonl"

    struct Ending: Equatable {
        var outcome: String      // crash, gpu_lost or boot_failed
        var time: Date
        var text: String {
            switch outcome {
            case "gpu_lost": return "The graphics stopped working last time"
            case "boot_failed": return "The game didn't start last time"
            default: return "The game crashed last time"
            }
        }
    }

    /// For each reachable game whose last session didn't end normally. A session with no end line
    /// isn't counted: swiping a game away looks the same as iOS closing it, so it can't be told apart.
    @MainActor
    static func lastEndings(_ games: [Game]) -> [String: Ending] {
        var out: [String: Ending] = [:]
        for g in games {
            guard let url = GameConfig.dataFolder(g)?.appendingPathComponent("Documents/\(fileName)"),
                  let data = try? Data(contentsOf: url) else { continue }
            // keep the file small: nxnative only appends, Den trims old sessions away
            if data.count > 64_000, let text = String(data: data, encoding: .utf8) {
                let tail = text.split(separator: "\n").suffix(200).joined(separator: "\n") + "\n"
                try? tail.write(to: url, atomically: true, encoding: .utf8)
            }
            var lastEnd: (outcome: String, t: Double)?
            for line in data.split(separator: UInt8(ascii: "\n")) {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let ev = obj["ev"] as? String else { continue }
                let t = (obj["t"] as? Double) ?? 0
                if ev == "end", let o = obj["outcome"] as? String { lastEnd = (o, t) }
                if ev == "start", let e = lastEnd, t > e.t { lastEnd = nil }   // a newer session started
            }
            if let e = lastEnd, e.outcome != "quit" {
                out[g.id] = Ending(outcome: e.outcome, time: Date(timeIntervalSince1970: e.t))
            }
        }
        return out
    }
}
