import SwiftUI

/// One place that holds the screen's settings, loaded once when the screen opens, so nothing on
/// screen is ever re-read from disk while you're changing it.
@MainActor
final class GameSettingsModel: ObservableObject {
    let game: Game
    let settings: [NXSetting]
    @Published var config: DenGameConfig
    @Published var error: String?

    init(game: Game) {
        self.game = game
        settings = GameConfig.settings(game) ?? []
        config = GameConfig.read(game)
    }

    func value(_ s: NXSetting) -> String { config.values[s.env] ?? s.def }
    func set(_ s: NXSetting, _ v: String) { config.values[s.env] = v; save() }
    func giveBack(_ s: NXSetting) { config.values[s.env] = nil; save() }
    func setSkip(_ on: Bool) { config.skipScreen = on; save() }
    func resetAll() { config.values = [:]; save() }
    func setExtra(_ text: String) { config.extra = text; save() }
    private func save() { error = GameConfig.write(config, for: game) }
}

/// Edits a game's nxnative settings from Den. Changes are saved to the game's env.txt straight away
/// and apply the next time the game starts.
struct GameSettingsView: View {
    @EnvironmentObject var controller: ControllerInput
    @Environment(\.dismiss) private var dismiss
    let game: Game
    @StateObject private var model: GameSettingsModel
    @State private var pad: String? = "skip"
    @State private var extraText: String

    init(game: Game) {
        self.game = game
        let m = GameSettingsModel(game: game)
        _model = StateObject(wrappedValue: m)
        _extraText = State(initialValue: m.config.extra ?? "")
    }

    private var settings: [NXSetting] { model.settings }
    private var config: DenGameConfig { model.config }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if let error = model.error {
                        Section { Text(error).foregroundStyle(.red) }
                    }
                    Section {
                        Toggle("Skip nxnative's settings screen", isOn: Binding(
                            get: { model.config.skipScreen },
                            set: { model.setSkip($0) }))
                            .padRow("skip", pad, controller)
                    } footer: {
                        Text("On: Play goes straight into the game with the settings below and the ones you last saved in the game. Off: nxnative's screen shows as usual.")
                    }

                    if settings.isEmpty {
                        Section {
                            Text("This game's settings list wasn't found. It may have been built without nxnative's settings screen.")
                                .foregroundStyle(.secondary)
                        }
                    }

                    ForEach(sections, id: \.self) { sec in
                        Section(sec) {
                            ForEach(visibleRows(in: sec)) { s in
                                NXSettingRow(setting: s, value: model.value(s), mine: model.config.values[s.env] != nil,
                                             set: { model.set(s, $0) }, giveBack: { model.giveBack(s) })
                                    .padRow(s.env, pad, controller)
                            }
                        }
                    }

                    Section {
                        TextEditor(text: $extraText)
                            .font(.footnote.monospaced())
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 110)
                        if extraText != (model.config.extra ?? "") {
                            Button("Save these lines") { model.setExtra(extraText) }
                        }
                    } header: { Text("Extra lines in env.txt") } footer: {
                        Text("The game's own env.txt lines, one KEY=VALUE per line (# starts a note). Den keeps them exactly as written. A setting Den sets above wins over the same key here. Applies from the next start.")
                    }

                    if !config.values.isEmpty {
                        Section {
                            Button("Give every setting back to the game", role: .destructive) { model.resetAll() }
                            .padRow("resetAll", pad, controller)
                        } footer: {
                            Text("A setting picked here is locked in nxnative's own screen and in-game menu (shown as fixed) until you give it back.")
                        }
                    }

                }
                .onChange(of: pad) { _, id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .navigationTitle(game.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onAppear { controller.push("gamesettings") { handlePad($0) } }
        .onDisappear { controller.pop("gamesettings") }
    }

    // MARK: rows

    private var sections: [String] {
        settings.reduce(into: []) { if !$0.contains($1.sectionTitle) { $0.append($1.sectionTitle) } }
    }

    private func value(_ s: NXSetting) -> String { model.value(s) }

    private func visible(_ s: NXSetting) -> Bool {
        guard let n = s.needs, let eq = n.firstIndex(of: "=") else { return true }
        let key = String(n[..<eq]), want = String(n[n.index(after: eq)...])
        guard let other = settings.first(where: { $0.env == key }) else { return true }
        return value(other) == want
    }

    private func visibleRows(in sec: String) -> [NXSetting] {
        settings.filter { $0.sectionTitle == sec && visible($0) }
    }

    // MARK: controller

    private var padItems: [String] {
        var items = ["skip"]
        for sec in sections { items += visibleRows(in: sec).map(\.env) }
        if !config.values.isEmpty { items.append("resetAll") }
        return items
    }

    private func handlePad(_ e: ControllerInput.Event) {
        let s = settings.first { $0.env == pad }
        switch e {
        case .b: dismiss()
        case .up: pad = PadNav.step(padItems, from: pad, by: -1)
        case .down: pad = PadNav.step(padItems, from: pad, by: 1)
        case .left, .right:
            guard let s else { return }
            UISound.move.play()
            model.set(s, s.stepped(value(s), by: e == .left ? -1 : 1))
        case .a:
            UISound.select.play()
            if pad == "skip" { model.setSkip(!model.config.skipScreen) }
            else if pad == "resetAll" { model.resetAll(); pad = "skip" }
            else if let s { model.set(s, s.stepped(value(s), by: 1)) }
        case .x, .y:
            if let s, model.config.values[s.env] != nil { UISound.back.play(); model.giveBack(s) }
        default: break
        }
    }
}


/// One setting's row. It gets its value passed in on every update and keeps no state of its own,
/// so a row that scrolls away and back always shows what's saved.
struct NXSettingRow: View {
    let setting: NXSetting
    let value: String
    let mine: Bool
    let set: (String) -> Void
    let giveBack: () -> Void

    var body: some View {
        let s = setting
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.label)
                    Text(mine ? "Set in Den" : (s.isDefault(value) ? "Game's choice (tested default)" : "Game's choice"))
                        .font(.caption).foregroundStyle(mine ? Theme.accent : .secondary)
                }
                Spacer()
                switch s.kind {
                case "toggle":
                    Button { set(s.stepped(value, by: 1)) } label: {
                        Text(s.display(value))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(value == s.onValue ? Theme.accentInk : Theme.ink)
                            .frame(minWidth: 54)
                            .padding(.vertical, 6).padding(.horizontal, 10)
                            .background(value == s.onValue ? Theme.accent : Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.borderless)
                case "choice":
                    Menu {
                        ForEach(s.options ?? [], id: \.self) { o in
                            Button { set(o[0]) } label: {
                                if o[0] == value { Label(o.count > 1 ? o[1] : o[0], systemImage: "checkmark") }
                                else { Text(o.count > 1 ? o[1] : o[0]) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) { Text(s.display(value)); Image(systemName: "chevron.up.chevron.down").font(.caption) }
                    }
                default:
                    HStack(spacing: 10) {
                        Button { set(s.stepped(value, by: -1)) } label: { Image(systemName: "minus.circle") }
                        Text(s.display(value)).monospacedDigit().frame(minWidth: 56)
                        Button { set(s.stepped(value, by: 1)) } label: { Image(systemName: "plus.circle") }
                    }
                    .buttonStyle(.borderless)
                }
                if mine {
                    Button(action: giveBack) { Image(systemName: "arrow.uturn.backward.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Give back to the game")
                }
            }
            if !s.note.isEmpty { Text(s.note).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}
