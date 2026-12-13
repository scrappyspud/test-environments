import SwiftUI

/// Edits a game's nxnative settings from Den. Changes are saved to the game's env.txt straight away
/// and apply the next time the game starts.
struct GameSettingsView: View {
    @EnvironmentObject var controller: ControllerInput
    @Environment(\.dismiss) private var dismiss
    let game: Game
    @State private var settings: [NXSetting] = []
    @State private var config = DenGameConfig()
    @State private var error: String?
    @State private var pad: String? = "skip"

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section {
                        Toggle("Skip nxnative's settings screen", isOn: Binding(
                            get: { config.skipScreen },
                            set: { config.skipScreen = $0; save() }))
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
                            ForEach(visibleRows(in: sec)) { s in row(s).padRow(s.env, pad, controller) }
                        }
                    }

                    if !config.values.isEmpty {
                        Section {
                            Button("Give every setting back to the game", role: .destructive) {
                                config.values = [:]; save()
                            }
                            .padRow("resetAll", pad, controller)
                        } footer: {
                            Text("A setting picked here is locked in nxnative's own screen and in-game menu (shown as fixed) until you give it back.")
                        }
                    }

                    if let error { Section { Text(error).foregroundStyle(.red) } }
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
        .onAppear {
            settings = GameConfig.settings(game) ?? []
            config = GameConfig.read(game)
            controller.push("gamesettings") { handlePad($0) }
        }
        .onDisappear { controller.pop("gamesettings") }
    }

    // MARK: rows

    private var sections: [String] {
        settings.reduce(into: []) { if !$0.contains($1.sectionTitle) { $0.append($1.sectionTitle) } }
    }

    private func value(_ s: NXSetting) -> String { config.values[s.env] ?? s.def }

    private func visible(_ s: NXSetting) -> Bool {
        guard let n = s.needs, let eq = n.firstIndex(of: "=") else { return true }
        let key = String(n[..<eq]), want = String(n[n.index(after: eq)...])
        guard let other = settings.first(where: { $0.env == key }) else { return true }
        return value(other) == want
    }

    private func visibleRows(in sec: String) -> [NXSetting] {
        settings.filter { $0.sectionTitle == sec && visible($0) }
    }

    private func set(_ s: NXSetting, _ v: String) {
        config.values[s.env] = v
        save()
    }

    private func giveBack(_ s: NXSetting) {
        config.values[s.env] = nil
        save()
    }

    @ViewBuilder private func row(_ s: NXSetting) -> some View {
        let v = value(s)
        let mine = config.values[s.env] != nil
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.label)
                    Text(mine ? "Set in Den" : (s.isDefault(v) ? "Game's choice (tested default)" : "Game's choice"))
                        .font(.caption).foregroundStyle(mine ? Theme.accent : .secondary)
                }
                Spacer()
                switch s.kind {
                case "toggle":
                    Toggle("", isOn: Binding(get: { v == s.onValue }, set: { set(s, $0 ? s.onValue : s.offValue) }))
                        .labelsHidden()
                case "choice":
                    Menu {
                        ForEach(s.options ?? [], id: \.self) { o in
                            Button(o.count > 1 ? o[1] : o[0]) { set(s, o[0]) }
                        }
                    } label: {
                        HStack(spacing: 4) { Text(s.display(v)); Image(systemName: "chevron.up.chevron.down").font(.caption) }
                    }
                default:
                    HStack(spacing: 10) {
                        Button { set(s, s.stepped(v, by: -1)) } label: { Image(systemName: "minus.circle") }
                        Text(s.display(v)).monospacedDigit().frame(minWidth: 56)
                        Button { set(s, s.stepped(v, by: 1)) } label: { Image(systemName: "plus.circle") }
                    }
                    .buttonStyle(.borderless)
                }
                if mine {
                    Button { giveBack(s) } label: { Image(systemName: "arrow.uturn.backward.circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Give back to the game")
                }
            }
            if !s.note.isEmpty { Text(s.note).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func save() {
        error = GameConfig.write(config, for: game)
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
            set(s, s.stepped(value(s), by: e == .left ? -1 : 1))
        case .a:
            UISound.select.play()
            if pad == "skip" { config.skipScreen.toggle(); save() }
            else if pad == "resetAll" { config.values = [:]; save(); pad = "skip" }
            else if let s { set(s, s.stepped(value(s), by: 1)) }
        case .x, .y:
            if let s, config.values[s.env] != nil { UISound.back.play(); giveBack(s) }
        default: break
        }
    }
}
