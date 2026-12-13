import Foundation

/// What Den hands to its Home Screen widget: a small JSON file and a few downsized pictures in
/// the shared app group folder (Den/Widget). The widget never downloads anything itself.
struct WidgetGame: Codable, Hashable {
    var id: String            // the LiveContainer folder, used in den://play?id=
    var name: String
    var art: String?          // file name in the widget folder (wide banner)
    var icon: String?         // file name in the widget folder (square)
    var seconds: Double
    var lastPlayed: Date?
}

struct WidgetSnapshot: Codable {
    var games: [WidgetGame] = []     // most recent first
    var totalSeconds: Double = 0
    var attention: Int = 0
    var updated = Date()

    static let fileName = "snapshot.json"

    /// The shared folder both Den and the widget can reach.
    static func folder() -> URL? {
        let fm = FileManager.default
        for g in SharedGroup.candidates() {
            if let url = fm.containerURL(forSecurityApplicationGroupIdentifier: g) {
                let f = url.appendingPathComponent("Den/Widget", isDirectory: true)
                return f
            }
        }
        return nil
    }

    static func load() -> WidgetSnapshot? {
        guard let f = folder(), let d = try? Data(contentsOf: f.appendingPathComponent(fileName)) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(WidgetSnapshot.self, from: d)
    }

    func save() {
        guard let f = WidgetSnapshot.folder() else { return }
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(self) { try? d.write(to: f.appendingPathComponent(WidgetSnapshot.fileName), options: .atomic) }
    }

    static func durationText(_ s: Double) -> String {
        let m = Int(s / 60)
        if m < 60 { return "\(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "\(h) h" : "\(h) h \(r) min"
    }
}

/// The app groups this binary was signed with, the way SideStore signs them (it adds the team ID).
enum SharedGroup {
    static let base = ["group.com.SideStore.SideStore", "group.com.rileytestut.AltStore"]

    static func candidates() -> [String] {
        var out: [String] = []
        if let g = entitlement("com.apple.security.application-groups") as? [String] { out += g }
        if out.isEmpty, let g = provision()?["com.apple.security.application-groups"] as? [String] { out += g }
        let team = (entitlement("com.apple.developer.team-identifier") as? String)
            ?? (provision()?["com.apple.developer.team-identifier"] as? String)
        if let team { for g in base { out.append("\(g).\(team)") } }
        out += base
        var seen = Set<String>()
        // The plain names only work when they were really granted; containerURL says so.
        return out.filter { seen.insert($0).inserted }
    }

    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias CopyFn = @convention(c) (AnyObject, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<AnyObject>?

    private static func entitlement(_ key: String) -> Any? {
        let h = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
        guard let c = dlsym(h, "SecTaskCreateFromSelf"), let v = dlsym(h, "SecTaskCopyValueForEntitlement") else { return nil }
        let create = unsafeBitCast(c, to: CreateFn.self), copy = unsafeBitCast(v, to: CopyFn.self)
        guard let task = create(nil)?.takeRetainedValue() else { return nil }
        return copy(task, key as CFString, nil)?.takeRetainedValue()
    }

    private static func provision() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let s = data.range(of: Data("<?xml".utf8)),
              let e = data.range(of: Data("</plist>".utf8), in: s.lowerBound..<data.endIndex),
              let p = try? PropertyListSerialization.propertyList(from: data.subdata(in: s.lowerBound..<e.upperBound), format: nil) as? [String: Any]
        else { return nil }
        return p["Entitlements"] as? [String: Any]
    }
}
