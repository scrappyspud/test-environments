import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The identity line nxnative writes for a game's data file (romfs.id):
/// `DMROMFSID1 title=<16 hex> version=<text> build=<text> size=<bytes> index=<16 hex>`.
/// Size and index decide a match: the same check the game itself runs when it starts.
struct RomfsID: Hashable {
    var title: String?
    var version: String?
    var size: Int64
    var index: String

    static func parse(_ text: String) -> RomfsID? {
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\r" || $0 == "\t" })
        guard parts.first == "DMROMFSID1" else { return nil }
        var d: [String: String] = [:]
        for p in parts.dropFirst() {
            if let eq = p.firstIndex(of: "=") { d[String(p[..<eq])] = String(p[p.index(after: eq)...]) }
        }
        guard let s = d["size"], let size = Int64(s), let index = d["index"]?.lowercased() else { return nil }
        let t = d["title"].flatMap { TitleID.find(in: $0) }
        return RomfsID(title: t, version: d["version"], size: size, index: index)
    }

    func line() -> String {
        "DMROMFSID1 title=\(title ?? "-") version=\(version ?? "linked") build=den size=\(size) index=\(index)\n"
    }

    func sameImage(as o: RomfsID) -> Bool { size == o.size && index == o.index }

    /// Size and FNV-1a 64 hash of the header and index of a data file, as nxnative computes them
    /// (dm/host/romfs_identity.h). Reads only the header and the index, never the game data.
    static func compute(_ url: URL) -> RomfsID? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let size = (try? fh.seekToEnd()).map({ Int64($0) }) else { return nil }
        try? fh.seek(toOffset: 0)
        guard let head = try? fh.read(upToCount: 32), head.count == 32,
              head.prefix(8) == Data("DMROMFS1".utf8) else { return nil }
        func u64(_ d: Data, _ at: Int) -> UInt64 {
            var v: UInt64 = 0
            for k in (0..<8).reversed() { v = v << 8 | UInt64(d[d.startIndex + at + k]) }
            return v
        }
        let ioff = u64(head, 8), isz = u64(head, 16)
        guard ioff >= 32, ioff <= UInt64(size), isz == UInt64(size) - ioff else { return nil }
        var h: UInt64 = 0xcbf29ce484222325
        func mix(_ d: Data) {
            var i = d.startIndex
            while i < d.endIndex {
                var w: UInt64 = 0
                for k in (0..<8).reversed() { w = w << 8 | UInt64(d[i + k]) }
                h = (h ^ w) &* 0x100000001b3
                i += 8
            }
        }
        mix(head)
        do {
            try fh.seek(toOffset: ioff)
            var left = isz
            let chunk: UInt64 = 1 << 20
            while left > 0 {
                let n = Int(min(left, chunk))
                guard var d = try fh.read(upToCount: n), d.count == n else { return nil }
                left -= UInt64(n)
                if d.count % 8 != 0 { d.append(Data(count: 8 - d.count % 8)) }
                mix(d)
            }
        } catch { return nil }
        return RomfsID(title: nil, version: nil, size: size, index: String(format: "%016llx", h))
    }
}

/// A game data file found on the drive.
struct DriveImage: Identifiable, Hashable {
    /// Emulator game files (PSP and others). They have no index to hash, so Den holds them to their size.
    static let otherExtensions: Set<String> = ["iso", "cso", "zso", "pbp", "chd"]
    var isRomfs: Bool { (path as NSString).pathExtension.lowercased() == "img" }

    var id: String { path }
    var path: String            // relative to the picked folder
    var size: Int64
    var modified: Date
    var sidecar: RomfsID?       // romfs.id beside it, when there is one
    var verified: Bool?         // nil = not checked yet; false = file doesn't match its ID
}

struct DriveLink: Codable, Hashable {
    var path: String
    var size: Int64
    var index: String
}

enum GameReadiness: Equatable {
    case notRequired, driveNotSetUp, driveMissing, otherDrive, fileMissing, wrongFile, checking, ready

    var blocks: Bool {
        switch self {
        case .driveMissing, .otherDrive, .fileMissing, .wrongFile, .checking: return true
        default: return false
        }
    }

    var label: String {
        switch self {
        case .notRequired: return "Doesn't use the drive"
        case .driveNotSetUp: return "Game Drive not set up"
        case .driveMissing: return "Drive not in"
        case .otherDrive: return "Not your drive"
        case .fileMissing: return "Game file not on drive"
        case .wrongFile: return "Wrong game file"
        case .checking: return "Checking game file…"
        case .ready: return "Ready on Game Drive"
        }
    }

    var icon: String {
        switch self {
        case .ready: return "checkmark.circle.fill"
        case .checking: return "hourglass"
        case .notRequired, .driveNotSetUp: return "externaldrive"
        default: return "exclamationmark.triangle.fill"
        }
    }
}

/// Watches Sir's own Game Drive. The drive's folder is picked once in Settings and kept as a
/// security-scoped bookmark. Den writes a small hidden tag file (.den-drive) into that folder, so only
/// that exact drive counts as connected. Game data files on it are matched to games by the romfs.id
/// beside them, or by a link made once in a game's Details.
@MainActor
final class GameDrive: ObservableObject {
    enum State: Equatable {
        case notSetUp
        case connected(freeBytes: Int64?)
        case missing
        case otherDrive
    }

    static weak var current: GameDrive?

    @Published private(set) var state: State = .notSetUp
    @Published private(set) var folderName: String?
    @Published private(set) var images: [DriveImage] = []
    @Published private(set) var links: [String: DriveLink] = [:]

    private let bookmarkKey = "den.driveBookmark"
    private let tagKey = "den.driveTag"
    private let linksKey = "den.driveLinks"
    private let tagFile = ".den-drive"
    private var timer: Timer?
    private var verifiedCache: [String: Bool] = [:]   // "path|size|mtime" -> matches its ID
    private var lastScanKey = ""

    init() {
        if let d = UserDefaults.standard.data(forKey: linksKey),
           let l = try? JSONDecoder().decode([String: DriveLink].self, from: d) { links = l }
        GameDrive.current = self
        refresh()
        setActive(true)
    }

    /// Checks the drive only while Den is on screen: every 4 s, or every 12 s in Low Power Mode.
    func setActive(_ on: Bool) {
        timer?.invalidate(); timer = nil
        guard on else { return }
        let every: TimeInterval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 12 : 4
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var isSetUp: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }
    var isConnected: Bool { if case .connected = state { return true }; return false }

    // MARK: setup

    func adopt(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return "Couldn't remember that folder."
        }
        let tag = UUID().uuidString
        do {
            try Data(tag.utf8).write(to: url.appendingPathComponent(tagFile), options: .atomic)
        } catch {
            return "Couldn't write Den's tag file to the drive (\(error.localizedDescription)). Is it read-only?"
        }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        UserDefaults.standard.set(tag, forKey: tagKey)
        lastScanKey = ""
        refresh()
        return nil
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: tagKey)
        images = []
        refresh()
    }

    // MARK: polling

    private func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let again = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(again, forKey: bookmarkKey)
        }
        return url
    }

    /// Runs with the drive folder opened; nil when it can't be reached.
    private func withFolder<T>(_ body: (URL) -> T) -> T? {
        guard let url = resolve() else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return body(url)
    }

    func refresh() {
        guard isSetUp else { set(.notSetUp, name: nil); return }
        let expected = UserDefaults.standard.string(forKey: tagKey)
        let result: (State, String, [DriveImage], String)? = withFolder { url in
            let found = (try? String(contentsOf: url.appendingPathComponent(tagFile), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let expected, found == expected else { return (.otherDrive, url.lastPathComponent, [], "") }
            let free = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map { Int64($0) }
            let imgs = scanImages(in: url)
            let key = imgs.map { "\($0.path)|\($0.size)|\($0.modified.timeIntervalSince1970)|\($0.sidecar?.index ?? "")" }.joined(separator: ",")
            return (.connected(freeBytes: free), url.lastPathComponent, imgs, key)
        }
        guard let r = result else { set(.missing, name: folderName); return }
        let (s, name, imgs, key) = r
        set(s, name: name)
        if key != lastScanKey {
            lastScanKey = key
            images = imgs.map { var i = $0; i.verified = verifiedCache[cacheKey(i)]; return i }
            verifyPending()
        }
    }

    private func set(_ s: State, name: String?) {
        if s != state {
            withAnimation(.easeInOut(duration: 0.3)) { state = s }
            if case .connected = s {} else { lastScanKey = ""; images = [] }
        }
        if name != folderName { folderName = name }
    }

    /// Data files (*.img, plus emulator game files) in the folder and up to two folders down, with the romfs.id beside each.
    private func scanImages(in root: URL) -> [DriveImage] {
        let fm = FileManager.default
        var out: [DriveImage] = []
        func walk(_ dir: URL, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]) else { return }
            let sidecarURL = dir.appendingPathComponent("romfs.id")
            let sidecar = (try? String(contentsOf: sidecarURL, encoding: .utf8)).flatMap(RomfsID.parse)
            let imgs = items.filter { $0.pathExtension.lowercased() == "img" }
            let others = items.filter { DriveImage.otherExtensions.contains($0.pathExtension.lowercased()) }
            for img in imgs + others {
                let isImg = img.pathExtension.lowercased() == "img"
                let v = try? img.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let rel = String(img.path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                out.append(DriveImage(path: rel, size: Int64(v?.fileSize ?? 0), modified: v?.contentModificationDate ?? .distantPast,
                                      sidecar: isImg && imgs.count == 1 ? sidecar : nil, verified: nil))
            }
            guard depth < 2 else { return }
            for item in items where (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                if item.lastPathComponent.hasPrefix(".") { continue }
                walk(item, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return out
    }

    private func cacheKey(_ i: DriveImage) -> String { "\(i.path)|\(i.size)|\(i.modified.timeIntervalSince1970)" }

    /// The expected identity of an image: its romfs.id, or the link made in Details.
    private func expectedID(for img: DriveImage) -> RomfsID? {
        if let s = img.sidecar { return s }
        if let l = links.values.first(where: { $0.path == img.path }) { return RomfsID(title: nil, version: nil, size: l.size, index: l.index) }
        return nil
    }

    /// Hashes each data file's index once (off the main thread) and compares it to its expected identity.
    private func verifyPending() {
        let todo = images.filter { $0.verified == nil && expectedID(for: $0) != nil }
        guard !todo.isEmpty, let root = resolve() else { return }
        let jobs = todo.map { ($0, expectedID(for: $0)!) }
        Task.detached(priority: .utility) { [weak self] in
            let scoped = root.startAccessingSecurityScopedResource()
            defer { if scoped { root.stopAccessingSecurityScopedResource() } }
            for (img, want) in jobs {
                let ok: Bool
                if img.isRomfs {
                    let got = RomfsID.compute(root.appendingPathComponent(img.path))
                    ok = got.map { $0.sameImage(as: want) } ?? false
                } else {
                    ok = img.size == want.size   // emulator files: the size the file had when you linked it
                }
                await MainActor.run {
                    guard let self else { return }
                    self.verifiedCache[self.cacheKey(img)] = ok
                    if let i = self.images.firstIndex(where: { $0.path == img.path && $0.size == img.size }) { self.images[i].verified = ok }
                }
            }
        }
    }

    // MARK: games

    func image(for game: Game) -> DriveImage? {
        if let l = links[game.id], let img = images.first(where: { $0.path == l.path }) { return img }
        if let tid = game.titleID?.uppercased() {
            return images.first { $0.sidecar?.title?.uppercased() == tid }
        }
        return nil
    }

    func readiness(for game: Game) -> GameReadiness {
        guard game.needsDrive ?? (game.titleID != nil) else { return .notRequired }
        switch state {
        case .notSetUp: return .driveNotSetUp
        case .missing: return .driveMissing
        case .otherDrive: return .otherDrive
        case .connected: break
        }
        guard let img = image(for: game) else { return .fileMissing }
        if let want = expectedID(for: img), want.size != img.size { return .wrongFile }
        // a shared game carries the identity it expects inside its own bundle: hold the file to that too
        if game.isShared, let bundle = LCBridge.sharedAppsFolder?.appendingPathComponent(game.id),
           let text = try? String(contentsOf: bundle.appendingPathComponent("romfs.id"), encoding: .utf8),
           let expected = RomfsID.parse(text), expected.size != img.size || (img.sidecar.map { !$0.sameImage(as: expected) } ?? false) {
            return .wrongFile
        }
        switch img.verified {
        case .some(true): return .ready
        case .some(false): return .wrongFile
        case .none: return expectedID(for: img) == nil ? .ready : .checking
        }
    }

    /// Why a game can't start right now, or nil when it can.
    func blockReason(for game: Game) -> String? {
        let r = readiness(for: game)
        guard r.blocks else { return nil }
        switch r {
        case .driveMissing: return "Plug in your Game Drive to play \(game.displayName)."
        case .otherDrive: return "That's not your Game Drive. Plug in yours to play \(game.displayName)."
        case .fileMissing: return "\(game.displayName)'s game file isn't on the drive. Link it in Details."
        case .wrongFile:
            if let img = image(for: game), !img.isRomfs { return "\(game.displayName)'s game file on the drive has changed since you linked it. Link it again in Details." }
            return "\(game.displayName)'s game file on the drive doesn't match this build. Copy the right RomFS.img over."
        case .checking: return "Still checking \(game.displayName)'s game file. Try again in a moment."
        default: return nil
        }
    }

    /// Unclaimed data files, for linking by hand.
    func unlinkedImages(excluding game: Game) -> [DriveImage] {
        let claimed = Set(links.filter { $0.key != game.id }.map(\.value.path))
        return images.filter { !claimed.contains($0.path) }
    }

    /// Links a data file to a game: hashes it, remembers it, and writes a romfs.id beside it when its folder has none.
    func link(_ img: DriveImage, to game: Game) async -> String? {
        guard let root = resolve() else { return "The drive isn't reachable." }
        let titleID = game.titleID
        let result: (RomfsID?, Bool) = await Task.detached(priority: .userInitiated) {
            let scoped = root.startAccessingSecurityScopedResource()
            defer { if scoped { root.stopAccessingSecurityScopedResource() } }
            let fileURL = root.appendingPathComponent(img.path)
            if !img.isRomfs {
                // emulator game files: remembered by path and size, nothing written beside them
                let size = ((try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map { Int64($0) } ?? img.size
                return (RomfsID(title: nil, version: nil, size: size, index: "file"), false)
            }
            guard var id = RomfsID.compute(fileURL) else { return (nil, false) }
            id.title = titleID
            var wrote = false
            let side = fileURL.deletingLastPathComponent().appendingPathComponent("romfs.id")
            let siblings = (try? FileManager.default.contentsOfDirectory(atPath: side.deletingLastPathComponent().path)) ?? []
            if !FileManager.default.fileExists(atPath: side.path), siblings.filter({ $0.lowercased().hasSuffix(".img") }).count == 1 {
                wrote = (try? Data(id.line().utf8).write(to: side, options: .atomic)) != nil
            }
            return (id, wrote)
        }.value
        guard let id = result.0 else { return "That file isn't a complete game data file (still copying?)." }
        links[game.id] = DriveLink(path: img.path, size: id.size, index: id.index)
        if let d = try? JSONEncoder().encode(links) { UserDefaults.standard.set(d, forKey: linksKey) }
        verifiedCache[cacheKey(img)] = true
        lastScanKey = ""
        refresh()
        return nil
    }

    func unlink(_ game: Game) {
        links[game.id] = nil
        if let d = try? JSONEncoder().encode(links) { UserDefaults.standard.set(d, forKey: linksKey) }
        lastScanKey = ""
        refresh()
    }

    /// Title IDs of data files on the drive that carry a romfs.id, for adding tiles automatically.
    var titlesOnDrive: [String] {
        Array(Set(images.compactMap { $0.sidecar?.title?.uppercased() })).sorted()
    }

    // MARK: text

    var shortText: String {
        switch state {
        case .notSetUp, .connected: return "Game Drive"
        case .missing: return "Drive not in"
        case .otherDrive: return "Not your drive"
        }
    }

    var detailText: String {
        switch state {
        case .notSetUp:
            return "Not set up. Plug in your Game Drive and pick its folder."
        case .connected(let free):
            var s = "Connected: \(folderName ?? "drive"), \(images.count) game file\(images.count == 1 ? "" : "s")"
            if let free { s += ", \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free" }
            return s
        case .missing:
            return "Not plugged in."
        case .otherDrive:
            return "A drive is there, but it isn't the Game Drive you picked."
        }
    }
}

/// The small status item in the top bar.
struct DriveBadge: View {
    @EnvironmentObject var drive: GameDrive
    var ink: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Image(systemName: "externaldrive.fill")
            Text(drive.shortText)
        }
        .font(Theme.rounded(15, .semibold))
        .foregroundStyle(ink)
        .accessibilityLabel(drive.detailText)
    }

    private var dot: Color {
        switch drive.state {
        case .connected: return Color(red: 0.42, green: 0.86, blue: 0.55)
        case .notSetUp: return Color.gray
        case .missing, .otherDrive: return Color(red: 0.96, green: 0.45, blue: 0.4)
        }
    }
}

/// Folder picker for choosing the Game Drive.
struct DriveFolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        p.allowsMultipleSelection = false
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { onPick(u) }
        }
    }
}
