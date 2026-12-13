import Foundation
import SwiftUI

/// Reads nxnative's cloud saves folder (the one picked in the game's own Cloud saves row) to show
/// when each game's save was last sent. nxnative does the syncing; Den only looks.
/// Layout (nxnative save_sync.c): <folder>/<TITLE ID>/save.dmsync, header "DMSYNC1\n", u32 version,
/// u32 entries, 32 hex hash, i64 saved at 48, title[24] at 56, device[64] at 80.
struct CloudSaveInfo {
    var saved: Date
    var device: String
    var notDownloaded = false
}

@MainActor
final class CloudSaves: ObservableObject {
    static let shared = CloudSaves()
    private let key = "den.cloudBookmark"
    @Published private(set) var folderName: String?
    @Published private(set) var revision = 0

    init() { folderName = resolve()?.lastPathComponent }

    var isSetUp: Bool { UserDefaults.standard.data(forKey: key) != nil }

    func adopt(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let b = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return "Couldn't remember that folder."
        }
        UserDefaults.standard.set(b, forKey: key)
        folderName = url.lastPathComponent
        revision += 1
        return nil
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: key)
        folderName = nil
        revision += 1
    }

    func refresh() { folderName = resolve()?.lastPathComponent; revision += 1 }

    private func resolve() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let again = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(again, forKey: key)
        }
        return url
    }

    /// Den's settings backup sits in the same folder, next to nxnative's per-game folders.
    func writeBackup(_ data: Data) {
        guard let root = resolve() else { return }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        try? data.write(to: root.appendingPathComponent(SettingsVault.fileName), options: .atomic)
    }

    func readBackup() -> Data? {
        guard let root = resolve() else { return nil }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        let f = root.appendingPathComponent(SettingsVault.fileName)
        if !FileManager.default.fileExists(atPath: f.path) {
            try? FileManager.default.startDownloadingUbiquitousItem(at: f)
            return nil
        }
        return try? Data(contentsOf: f)
    }

    /// nil when there's no folder, no title ID or no cloud save yet for this game.
    func info(titleID: String?) -> CloudSaveInfo? {
        guard let tid = titleID?.uppercased(), let root = resolve() else { return nil }
        let scoped = root.startAccessingSecurityScopedResource()
        defer { if scoped { root.stopAccessingSecurityScopedResource() } }
        // The picked folder may be the one above the games, or a game's own folder.
        let candidates = [root.appendingPathComponent(tid), root]
        for dir in candidates {
            let f = dir.appendingPathComponent("save.dmsync")
            if dir == root && root.lastPathComponent.uppercased() != tid { continue }
            if let h = try? FileHandle(forReadingFrom: f) {
                defer { try? h.close() }
                guard let d = try? h.read(upToCount: 144), d.count >= 144,
                      d.prefix(8) == Data("DMSYNC1\n".utf8) else { continue }
                let secs = d.subdata(in: 48..<56).withUnsafeBytes { $0.loadUnaligned(as: Int64.self) }
                let dev = String(decoding: d.subdata(in: 80..<144).prefix { $0 != 0 }, as: UTF8.self)
                return CloudSaveInfo(saved: Date(timeIntervalSince1970: TimeInterval(Int64(littleEndian: secs))), device: dev)
            }
            // iCloud keeps a placeholder until the file is downloaded on this iPad.
            let placeholder = dir.appendingPathComponent(".save.dmsync.icloud")
            if FileManager.default.fileExists(atPath: placeholder.path) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: f)
                let date = (try? placeholder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
                return CloudSaveInfo(saved: date, device: "", notDownloaded: true)
            }
        }
        return nil
    }

    var statusLine: String {
        guard isSetUp else { return "Not set up" }
        return folderName.map { "Folder: \($0)" } ?? "Folder can't be opened. Pick it again."
    }
}
