import Foundation

struct DayTotal: Identifiable, Hashable {
    var id: Date { day }
    var day: Date
    var seconds: TimeInterval
    var minutes: Double { seconds / 60 }
}

enum Stats {
    /// The name set in Settings, or nil when none is set.
    static var playerName: String? {
        let n = (UserDefaults.standard.string(forKey: "den.playerName") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? nil : n
    }

    /// "Hello" or "Hello, <name>".
    static func addressed(_ phrase: String) -> String {
        if let n = playerName { return "\(phrase), \(n)" }
        return phrase
    }

    static func durationText(_ t: TimeInterval) -> String {
        let mins = Int((t / 60).rounded())
        if mins < 1 { return "under a minute" }
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60, m = mins % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    static func shortDuration(_ t: TimeInterval) -> String {
        let mins = Int((t / 60).rounded())
        if mins < 60 { return "\(mins)m" }
        let h = Double(mins) / 60
        return h < 10 ? String(format: "%.1fh", h) : "\(Int(h))h"
    }

    static func relative(_ d: Date?) -> String {
        guard let d else { return "Not played yet" }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today, \(d.formatted(date: .omitted, time: .shortened))" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day ?? 0
        if days < 7 { return "\(days) days ago" }
        return d.formatted(date: .abbreviated, time: .omitted)
    }

    /// Splits sessions across midnight so each day gets its own share.
    static func dailyTotals(_ sessions: [PlaySession], days: Int, now: Date = Date()) -> [DayTotal] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var totals: [Date: TimeInterval] = [:]
        for s in sessions {
            var cursor = s.start
            while cursor < s.end {
                let dayStart = cal.startOfDay(for: cursor)
                guard let next = cal.date(byAdding: .day, value: 1, to: dayStart) else { break }
                let segEnd = min(next, s.end)
                totals[dayStart, default: 0] += segEnd.timeIntervalSince(cursor)
                cursor = segEnd
            }
        }
        return (0..<days).reversed().compactMap { back in
            guard let d = cal.date(byAdding: .day, value: -back, to: today) else { return nil }
            return DayTotal(day: d, seconds: totals[d] ?? 0)
        }
    }

    /// Days in a row with any play, counting back from today (or yesterday, so an evening hasn't broken it yet).
    static func streak(_ sessions: [PlaySession], now: Date = Date()) -> Int {
        let cal = Calendar.current
        let played = Set(sessions.flatMap { [cal.startOfDay(for: $0.start), cal.startOfDay(for: $0.end)] })
        var day = cal.startOfDay(for: now)
        if !played.contains(day), let y = cal.date(byAdding: .day, value: -1, to: day) { day = y }
        var n = 0
        while played.contains(day) {
            n += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return n
    }

    static func bestStreak(_ sessions: [PlaySession]) -> Int {
        let cal = Calendar.current
        let days = Set(sessions.map { cal.startOfDay(for: $0.start) }).sorted()
        var best = 0, run = 0
        var prev: Date?
        for d in days {
            if let p = prev, let next = cal.date(byAdding: .day, value: 1, to: p), cal.isDate(next, inSameDayAs: d) { run += 1 } else { run = 1 }
            best = max(best, run)
            prev = d
        }
        return best
    }

    static func nightOwlShare(_ sessions: [PlaySession]) -> Double {
        let total = sessions.reduce(0) { $0 + $1.duration }
        guard total > 0 else { return 0 }
        let cal = Calendar.current
        let night = sessions.filter {
            let h = cal.component(.hour, from: $0.start)
            return h >= 22 || h < 4
        }.reduce(0) { $0 + $1.duration }
        return night / total
    }

    /// A light-hearted way to picture a total.
    static func funComparison(_ t: TimeInterval) -> String? {
        let hours = t / 3600
        if hours < 0.5 { return nil }
        if hours < 2 { return "About \(Int((t / 60 / 22).rounded())) sitcom episodes' worth." }
        if hours < 24 { return "That's roughly \(String(format: "%.1f", hours / 2)) films back to back." }
        if hours < 24 * 7 { return "Enough to fly London to Sydney \(String(format: "%.1f", hours / 22)) times." }
        return "That's \(String(format: "%.1f", hours / 24)) whole days. Legendary."
    }

    static func milestone(for t: TimeInterval) -> String? {
        let marks: [Double] = [1, 5, 10, 25, 50, 100, 200, 500]
        let h = t / 3600
        guard let m = marks.last(where: { h >= $0 }) else { return nil }
        return "\(Int(m))+ hours club"
    }
}
