import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Watches for Sir's own Game Drive. The drive's folder is picked once in Settings and kept as a
/// security-scoped bookmark. Den writes a small hidden tag file (.den-drive) into that folder, so only
/// that exact drive counts as "connected", not any other pen drive.
@MainActor
final class GameDrive: ObservableObject {
    enum State: Equatable {
        case notSetUp
        case connected(images: Int, freeBytes: Int64?)
        case missing
        case otherDrive
    }

    @Published private(set) var state: State = .notSetUp
    @Published private(set) var folderName: String?

    private let bookmarkKey = "den.driveBookmark"
    private let tagKey = "den.driveTag"
    private let tagFile = ".den-drive"
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var isSetUp: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    /// Remembers the folder picked in Settings and tags it.
    func adopt(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return "Couldn't remember that folder."
        }
        let tag = UUID().uuidString
        let tagURL = url.appendingPathComponent(tagFile)
        do {
            try Data(tag.utf8).write(to: tagURL, options: .atomic)
        } catch {
            return "Couldn't write Den's tag file to the drive (\(error.localizedDescription)). Is it read-only?"
        }
        UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
        UserDefaults.standard.set(tag, forKey: tagKey)
        refresh()
        return nil
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        UserDefaults.standard.removeObject(forKey: tagKey)
        refresh()
    }

    func refresh() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            set(.notSetUp, name: nil); return
        }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            set(.missing, name: folderName); return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path) else { set(.missing, name: name); return }
        let expected = UserDefaults.standard.string(forKey: tagKey)
        let found = (try? String(contentsOf: url.appendingPathComponent(tagFile), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let expected, found == expected else { set(.otherDrive, name: name); return }
        if stale, let again = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(again, forKey: bookmarkKey)
        }
        let free = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map { Int64($0) }
        set(.connected(images: countImages(in: url), freeBytes: free), name: name)
    }

    private func set(_ s: State, name: String?) {
        if s != state { withAnimation(.easeInOut(duration: 0.3)) { state = s } }
        if name != folderName { folderName = name }
    }

    /// Game data files (RomFS images) in the folder or one level down.
    private func countImages(in url: URL) -> Int {
        let fm = FileManager.default
        func images(_ dir: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
        }
        var n = 0
        for item in images(url) {
            if item.pathExtension.lowercased() == "img" { n += 1; continue }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                n += images(item).filter { $0.pathExtension.lowercased() == "img" }.count
            }
        }
        return n
    }

    var shortText: String {
        switch state {
        case .notSetUp: return "Game Drive"
        case .connected: return "Game Drive"
        case .missing: return "Drive not in"
        case .otherDrive: return "Not your drive"
        }
    }

    var detailText: String {
        switch state {
        case .notSetUp:
            return "Not set up. Plug in your Game Drive and pick its folder."
        case .connected(let images, let free):
            var s = "Connected: \(folderName ?? "drive"), \(images) game file\(images == 1 ? "" : "s")"
            if let free { s += ", \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free" }
            return s
        case .missing:
            return "Not plugged in."
        case .otherDrive:
            return "A drive is there, but it isn't the Game Drive you picked."
        }
    }
}

/// The small status pill in the top bar.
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
