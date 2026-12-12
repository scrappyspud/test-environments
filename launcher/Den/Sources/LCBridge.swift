import Foundation
import UIKit
import Security

/// An app that LiveContainer keeps in its shared folder ("Convert to Shared App").
struct SharedApp: Identifiable, Hashable {
    var id: String { folder }
    var folder: String
    var bundleID: String
    var name: String
    var titleID: String?
    var lastLaunched: Date?
    var isHidden: Bool
    var iconPath: String?

    var looksLikeGame: Bool { bundleID.hasPrefix("org.nxnative.") || titleID != nil }
}

/// Talks to LiveContainer the same way its own second and third copies do:
/// through the SideStore/AltStore app group and the `livecontainer://` URL scheme.
enum LCBridge {
    static let baseGroups = ["group.com.SideStore.SideStore", "group.com.rileytestut.AltStore"]

    // MARK: app group

    /// App groups this copy of Den was signed with. SideStore adds the team ID to the end.
    static func signedGroups() -> [String] {
        var out: [String] = []
        if let groups = entitlement("com.apple.security.application-groups") as? [String] { out += groups }
        if out.isEmpty, let groups = provisionGroups() { out += groups }
        if let team = teamID() {
            for g in baseGroups { out.append("\(g).\(team)") }
        }
        out += baseGroups
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    static var groupURL: URL? = findGroup()

    static func refreshGroup() { groupURL = findGroup() }

    private static func findGroup() -> URL? {
        let fm = FileManager.default
        var fallback: URL?
        for g in signedGroups() {
            guard let url = fm.containerURL(forSecurityApplicationGroupIdentifier: g) else { continue }
            if fm.fileExists(atPath: url.appendingPathComponent("LiveContainer").path) { return url }
            if fallback == nil { fallback = url }
        }
        return fallback
    }

    static var lcFolder: URL? { groupURL?.appendingPathComponent("LiveContainer") }
    static var sharedAppsFolder: URL? { lcFolder?.appendingPathComponent("Applications") }

    static var statusText: String {
        guard groupURL != nil else { return "No shared folder. Den needs to be installed with SideStore." }
        guard let f = sharedAppsFolder, FileManager.default.fileExists(atPath: f.path) else {
            return "Connected. LiveContainer has no shared apps yet."
        }
        let n = (try? FileManager.default.contentsOfDirectory(atPath: f.path).filter { $0.hasSuffix(".app") }.count) ?? 0
        return "Connected. \(n) shared app\(n == 1 ? "" : "s") in LiveContainer."
    }

    // MARK: shared apps

    static func sharedApps() -> [SharedApp] {
        guard let folder = sharedAppsFolder,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        var apps: [SharedApp] = []
        for name in names.sorted() where name.hasSuffix(".app") {
            let bundle = folder.appendingPathComponent(name)
            guard let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist")) as? [String: Any] else { continue }
            let lc = NSDictionary(contentsOf: bundle.appendingPathComponent("LCAppInfo.plist")) as? [String: Any] ?? [:]
            let bid = info["CFBundleIdentifier"] as? String ?? String(name.dropLast(4))
            let display = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? bid
            var tid = (info["DMTitleID"] as? String).flatMap { $0.isEmpty ? nil : $0.uppercased() }
            if tid == nil { tid = TitleID.find(in: bid) }
            apps.append(SharedApp(folder: name, bundleID: bid, name: display, titleID: tid,
                                  lastLaunched: lc["lastLaunched"] as? Date,
                                  isHidden: (lc["isHidden"] as? Bool) ?? false,
                                  iconPath: iconPath(bundle: bundle, info: info)))
        }
        return apps
    }

    static func iconPath(bundle: URL, info: [String: Any]) -> String? {
        let fm = FileManager.default
        // LiveContainer caches a rendered icon inside the bundle
        for cached in ["LCAppIconLight.png", "LCAppIconDark.png"] {
            let p = bundle.appendingPathComponent(cached).path
            if fm.fileExists(atPath: p) { return p }
        }
        var names: [String] = []
        for key in ["CFBundleIcons~ipad", "CFBundleIcons"] {
            if let icons = info[key] as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String] { names += files.reversed() }
        }
        for n in names {
            for suffix in ["@3x.png", "@2x~ipad.png", "@2x.png", "~ipad.png", ".png", ""] {
                let p = bundle.appendingPathComponent(n + suffix).path
                if fm.fileExists(atPath: p) { return p }
            }
        }
        return nil
    }

    /// The game's own icon, when LiveContainer shares it.
    static func icon(for folder: String) -> UIImage? {
        guard let bundle = sharedAppsFolder?.appendingPathComponent(folder),
              let info = NSDictionary(contentsOf: bundle.appendingPathComponent("Info.plist")) as? [String: Any],
              let p = iconPath(bundle: bundle, info: info) else { return nil }
        return UIImage(contentsOfFile: p)
    }

    // MARK: launching

    static func launchURL(folder: String, scheme: String) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "livecontainer-launch"
        c.queryItems = [URLQueryItem(name: "bundle-name", value: folder)]
        return c.url
    }

    // MARK: entitlements

    private typealias SecTaskCreateFromSelfFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SecTaskCopyValueFn = @convention(c) (AnyObject, CFString, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<AnyObject>?

    static func entitlement(_ key: String) -> Any? {
        let h = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let createSym = dlsym(h, "SecTaskCreateFromSelf"),
              let copySym = dlsym(h, "SecTaskCopyValueForEntitlement") else { return nil }
        let create = unsafeBitCast(createSym, to: SecTaskCreateFromSelfFn.self)
        let copy = unsafeBitCast(copySym, to: SecTaskCopyValueFn.self)
        guard let task = create(nil)?.takeRetainedValue() else { return nil }
        return copy(task, key as CFString, nil)?.takeRetainedValue()
    }

    static func teamID() -> String? {
        if let t = entitlement("com.apple.developer.team-identifier") as? String { return t }
        if let e = provisionEntitlements(), let t = e["com.apple.developer.team-identifier"] as? String { return t }
        return nil
    }

    private static func provisionEntitlements() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else { return nil }
        return plist["Entitlements"] as? [String: Any]
    }

    private static func provisionGroups() -> [String]? {
        provisionEntitlements()?["com.apple.security.application-groups"] as? [String]
    }
}
