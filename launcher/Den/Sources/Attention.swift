import SwiftUI

/// Things that need Sir: Den gathers them here, shows a count on the bell and on the widget, and
/// each one can be opened or put away with "Got it" (it comes back only if the problem changes).
struct AttentionItem: Identifiable, Hashable {
    var id: String            // includes the state, so a new problem shows again after "Got it"
    var icon: String
    var text: String
    var gameID: String?
    var opensSettings = false
}

@MainActor
enum Attention {
    private static let dismissedKey = "den.attentionDismissed"

    static func items(_ library: Library, _ drive: GameDrive) -> [AttentionItem] {
        var out: [AttentionItem] = []
        let cloud = CloudSaves.shared
        if cloud.isSetUp && cloud.folderName == nil {
            out.append(AttentionItem(id: "cloud-lost", icon: "icloud.slash",
                                     text: "Den can't open your cloud saves folder anymore (this can happen after SideStore re-signs). Pick it again in Settings.",
                                     opensSettings: true))
        }
        for g in library.games {
            let name = g.displayName
            if GameConfig.notInstalled(g) {
                out.append(AttentionItem(id: "notinstalled|\(g.id)", icon: "app.dashed",
                                         text: "\(name) isn't installed in LiveContainer.", gameID: g.id))
            }
            if let e = GameConfig.lastErrors[g.id] {
                out.append(AttentionItem(id: "saveerr|\(g.id)", icon: "exclamationmark.triangle.fill", text: "\(name): \(e)", gameID: g.id))
            }
            if SettingsVault.failedRestores.contains(g.id) {
                out.append(AttentionItem(id: "restore|\(g.id)", icon: "arrow.counterclockwise.circle",
                                         text: "\(name): Den couldn't put its settings back after the reinstall.", gameID: g.id))
            }
            if drive.isConnected {
                let r = drive.readiness(for: g)
                if r == .wrongFile || r == .fileMissing {
                    out.append(AttentionItem(id: "drive|\(g.id)|\(r.label)", icon: "externaldrive.badge.exclamationmark",
                                             text: "\(name): \(r.label.lowercased()).", gameID: g.id))
                }
            }
            if let c = library.crashNotes[g.id] {
                out.append(AttentionItem(id: "crash|\(g.id)|\(Int(c.time.timeIntervalSince1970))", icon: "bolt.trianglebadge.exclamationmark",
                                         text: "\(name): \(c.text.lowercased()) (\(Stats.relative(c.time))).", gameID: g.id))
            }
        }
        let dismissed = Set(UserDefaults.standard.stringArray(forKey: dismissedKey) ?? [])
        return out.filter { !dismissed.contains($0.id) }
    }

    static func dismiss(_ item: AttentionItem) {
        var d = UserDefaults.standard.stringArray(forKey: dismissedKey) ?? []
        d.append(item.id)
        UserDefaults.standard.set(Array(d.suffix(200)), forKey: dismissedKey)
    }
}

struct AttentionView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var drive: GameDrive
    @EnvironmentObject var controller: ControllerInput
    @Environment(\.dismiss) private var dismiss
    var open: (AttentionItem) -> Void
    @State private var tick = 0
    @State private var pad = 0

    var body: some View {
        let _ = tick
        let items = Attention.items(library, drive)
        NavigationStack {
            List {
                if items.isEmpty {
                    Label("All good. Nothing needs you right now.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: item.icon).foregroundStyle(Theme.accent).frame(width: 26)
                        Text(item.text)
                        Spacer()
                        if item.gameID != nil || item.opensSettings {
                            Button("Open") { open(item) }.buttonStyle(.bordered)
                        }
                        Button("Got it") { Attention.dismiss(item); tick += 1 }.buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground((controller.connected && pad == i) ? Theme.accent.opacity(0.28) : nil)
                }
            }
            .navigationTitle("Needs you")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            controller.push("attention") { e in
                let items = Attention.items(library, drive)
                switch e {
                case .b: dismiss()
                case .up: if pad > 0 { pad -= 1; UISound.move.play() }
                case .down: if pad < items.count - 1 { pad += 1; UISound.move.play() }
                case .a: if items.indices.contains(pad), items[pad].gameID != nil || items[pad].opensSettings { open(items[pad]) }
                case .x, .y:
                    if items.indices.contains(pad) { Attention.dismiss(items[pad]); tick += 1; pad = max(0, min(pad, items.count - 2)) }
                default: break
                }
            }
        }
        .onDisappear { controller.pop("attention") }
    }
}
