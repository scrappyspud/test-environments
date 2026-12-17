import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("den.lcScheme") private var lcScheme = "livecontainer"
    @AppStorage("den.region") private var region = "GB"
    @AppStorage("den.playerName") private var playerName = ""
    @AppStorage("den.sounds") private var sounds = true
    @EnvironmentObject var drive: GameDrive
    @State private var picking = false
    @State private var driveError: String?
    @State private var listStatus = ""
    @State private var busy = false
    @State private var groupStatus = LCBridge.statusText
    @EnvironmentObject var controller: ControllerInput
    @State private var pad: String? = "sounds"
    @State private var forgetArmed = false
    @State private var pickingCloud = false
    @ObservedObject private var cloud = CloudSaves.shared

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                Section {
                    TextField("Your name (optional)", text: $playerName)
                        .textInputAutocapitalization(.words)
                    Toggle("UI sounds", isOn: $sounds).padRow("sounds", pad, controller)
                    Picker("Shelf order", selection: $library.sortMode) {
                        ForEach(Library.sortModes, id: \.id) { m in Text(m.label).tag(m.id) }
                    }
                    .padRow("sort", pad, controller)
                } header: { Text("You") } footer: {
                    Text("Your name is used in the greeting and on your stats. Leave it empty for a plain greeting. Sounds follow the silent switch.")
                }

                Section {
                    LabeledContent("Status", value: drive.detailText)
                    Button(drive.isSetUp ? "Pick the drive folder again" : "Pick your Game Drive folder") { picking = true }
                        .padRow("pickDrive", pad, controller)
                    if drive.isSetUp {
                        Button(forgetArmed ? "Press again to forget this drive" : "Forget this drive", role: .destructive) { forgetTapped() }
                            .padRow("forgetDrive", pad, controller)
                    }
                    if let driveError { Text(driveError).foregroundStyle(.red) }
                } header: { Text("Game Drive") } footer: {
                    Text("With the drive plugged in, pick the folder that holds your game files (the drive itself is fine). Den puts a tiny hidden tag file (.den-drive) there, so only this exact drive shows as connected.")
                }

                Section {
                    LabeledContent("Status", value: cloud.statusLine)
                    Button(cloud.isSetUp ? "Pick the cloud saves folder again" : "Pick nxnative's cloud saves folder") { pickingCloud = true }
                        .padRow("pickCloud", pad, controller)
                    if cloud.isSetUp {
                        Button("Forget this folder", role: .destructive) { cloud.forget() }
                            .padRow("forgetCloud", pad, controller)
                    }
                } header: { Text("Cloud saves") } footer: {
                    Text("nxnative syncs saves itself: turn it on once in each game's Cloud saves row (on nxnative's settings screen) and pick an iCloud Drive folder. Pick the same folder here, and each game's page shows when its save was last sent. Den also keeps a copy of every game's settings there (Den game settings.json), so they come back after a reinstall, even of Den itself.")
                }

                Section {
                    LabeledContent("Last auto-stop", value: AutoStop.lastRun.map { Stats.relative($0) } ?? "Never yet")
                    Text("1. Open the Shortcuts app and go to Automation, then tap +.\n2. Pick App, choose LiveContainer, tick \"Is Closed\" (untick \"Is Opened\") and pick \"Run Immediately\".\n3. Tap Next, then New Blank Automation, add the action \"End play session\" (search Den), and tap Done.")
                        .font(.footnote)
                } header: { Text("Auto-stop playtime") } footer: {
                    Text("With this set up, swiping a game away stops the clock straight away, so you don't need to open Den. Other LiveContainer apps aren't affected: the action only acts on a game you started from Den. If you use LiveContainer2 or 3 for games, pick that app instead.")
                }

                Section {
                    LabeledContent("Last auto-start", value: AutoStop.lastStart.map { Stats.relative($0) } ?? "Never yet")
                    Text("1. In Shortcuts, Automation, tap +, pick App and choose the game. Tick \"Is Opened\" only, pick \"Run Immediately\", tap Next, then New Blank Automation, add \"Start play session\" (search Den) and tap Done. If you have more than one such game in Den, type the game's name in the action's Game box. For PSP games, pick PPSSPP as the app: a game you start from Den keeps the clock whatever name the action has.\n2. Make a second automation for the same game with \"Is Closed\" only and the action \"End play session\".")
                        .font(.footnote)
                } header: { Text("App Store and PSP games playtime") } footer: {
                    Text("With both set up, every session counts, even when you open the game from the Home Screen instead of Den.")
                }

                Section {
                    LabeledContent("Status", value: groupStatus)
                    Picker("Open games with", selection: $lcScheme) {
                        Text("LiveContainer").tag("livecontainer")
                        Text("LiveContainer2").tag("livecontainer2")
                        Text("LiveContainer3").tag("livecontainer3")
                    }
                    .padRow("lc", pad, controller)
                    Button("Check again") {
                        LCBridge.refreshGroup()
                        _ = library.syncShared(autoAddGames: true)
                        groupStatus = LCBridge.statusText
                    }
                    .padRow("checkLC", pad, controller)
                } header: { Text("LiveContainer") } footer: {
                    Text("Den asks LiveContainer to open each game, so LiveContainer's own settings for the game (Fix File Picker and the rest) still apply. Games you convert to shared apps in LiveContainer appear here by themselves.")
                }

                Section {
                    Picker("Region", selection: $region) {
                        Text("UK and Europe").tag("GB")
                        Text("United States").tag("US")
                    }
                    .padRow("region", pad, controller)
                    LabeledContent("Game list", value: listStatus)
                    Button {
                        downloadAll()
                    } label: {
                        HStack {
                            Text("Download list and refresh all details")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(busy)
                    .padRow("download", pad, controller)
                    Button("Clear cached art") { ImageCache.clear() }
                        .padRow("clearArt", pad, controller)
                } header: { Text("Game details and art") } footer: {
                    Text("Details come from the public titledb list (about 90 MB, downloaded once over Wi-Fi and refreshed every 30 days). Lookups happen only on this iPad.")
                }

                Section {
                    ShareLink(item: library.exportURL) { Label("Export play history", systemImage: "square.and.arrow.up") }
                    LabeledContent("Sessions recorded", value: "\(library.sessions.count)")
                } header: { Text("Your data") } footer: {
                    Text("Den keeps its shelf and play history in its own Documents folder, which you can also see in the Files app.")
                }

                Section("About") {
                    LabeledContent("Version", value: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?")
                    Text("Den is a home screen for your LiveContainer games, built by PAJI.")
                        .foregroundStyle(.secondary)
                }
            }
            .onChange(of: pad) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { controller.push("settings") { handlePad($0) } }
            .onDisappear { controller.pop("settings") }
            .onAppear(perform: refreshListStatus)
            .sheet(isPresented: $pickingCloud) {
                DriveFolderPicker { url in
                    pickingCloud = false
                    driveError = cloud.adopt(url)
                }
            }
            .sheet(isPresented: $picking) {
                DriveFolderPicker { url in
                    picking = false
                    driveError = drive.adopt(url)
                }
            }
            .onChange(of: region) { _, _ in refreshListStatus() }
        }
    }

    private func downloadAll() {
        busy = true
        Task {
            do {
                _ = try await GameInfoService.shared.ensureList(region: region, force: true)
                for g in library.games { await library.fetchInfo(for: g.id, force: true) }
            } catch {
                library.lastMessage = error.localizedDescription
            }
            busy = false
            refreshListStatus()
        }
    }

    private func forgetTapped() {
        if forgetArmed { drive.forget(); forgetArmed = false; pad = "pickDrive"; return }
        forgetArmed = true
        Task { try? await Task.sleep(for: .seconds(3)); forgetArmed = false }
    }

    private var padItems: [String] {
        var items = ["sounds", "sort", "pickDrive"]
        if drive.isSetUp { items.append("forgetDrive") }
        items.append("pickCloud")
        if cloud.isSetUp { items.append("forgetCloud") }
        items += ["lc", "checkLC", "region", "download", "clearArt"]
        return items
    }

    private func cycle<T: Equatable>(_ value: T, in all: [T], by d: Int) -> T {
        guard let i = all.firstIndex(of: value) else { return all[0] }
        return all[(i + d + all.count) % all.count]
    }

    private func handlePad(_ e: ControllerInput.Event) {
        if picking || pickingCloud {
            if e == .b { picking = false; pickingCloud = false }   // the system folder picker needs touch
            return
        }
        switch e {
        case .b: dismiss()
        case .up: pad = PadNav.step(padItems, from: pad, by: -1)
        case .down: pad = PadNav.step(padItems, from: pad, by: 1)
        case .left, .right:
            let d = e == .left ? -1 : 1
            if pad == "sort" {
                let ids = Library.sortModes.map(\.id)
                library.sortMode = cycle(library.sortMode, in: ids, by: d); UISound.move.play()
            } else if pad == "lc" { lcScheme = cycle(lcScheme, in: ["livecontainer", "livecontainer2", "livecontainer3"], by: d); UISound.move.play() }
            else if pad == "region" { region = cycle(region, in: ["GB", "US"], by: d); UISound.move.play() }
        case .a:
            UISound.select.play()
            switch pad ?? "" {
            case "sounds": sounds.toggle()
            case "sort": library.cycleSort()
            case "pickDrive": picking = true
            case "forgetDrive": forgetTapped()
            case "pickCloud": pickingCloud = true
            case "forgetCloud": cloud.forget(); pad = "pickCloud"
            case "lc": lcScheme = cycle(lcScheme, in: ["livecontainer", "livecontainer2", "livecontainer3"], by: 1)
            case "checkLC":
                LCBridge.refreshGroup()
                _ = library.syncShared(autoAddGames: true)
                groupStatus = LCBridge.statusText
            case "region": region = cycle(region, in: ["GB", "US"], by: 1)
            case "download": if !busy { downloadAll() }
            case "clearArt": ImageCache.clear(); library.lastMessage = "Cached art cleared."
            default: break
            }
        default: break
        }
    }

    private func refreshListStatus() {
        if let info = GameInfoService.shared.listInfo(region: region) {
            let mb = Double(info.bytes) / 1_000_000
            listStatus = String(format: "%.0f MB, %@", mb, info.date.formatted(date: .abbreviated, time: .omitted))
        } else {
            listStatus = "Not downloaded yet"
        }
    }
}

struct AddGameView: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var shared: [SharedApp] = []
    @State private var bundleID = ""
    @State private var name = ""
    @State private var storeName = ""
    @State private var storeShortcut = ""
    @State private var storeLink = ""
    @State private var storeKind: OtherGameInfo.Kind = .appStore

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if shared.isEmpty {
                        Text("No shared apps found in LiveContainer.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shared) { app in
                        HStack(spacing: 12) {
                            Group {
                                if let p = app.iconPath, let img = UIImage(contentsOfFile: p) {
                                    Image(uiImage: img).resizable()
                                } else {
                                    Image(systemName: "app.dashed").resizable().padding(8)
                                }
                            }
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading) {
                                Text(app.name)
                                Text(app.folder).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if library.games.contains(where: { $0.id == app.folder }) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                            } else {
                                Button("Add") {
                                    library.add(folder: app.folder, bundleID: app.bundleID, name: app.name,
                                                titleID: app.titleID, shared: true, lastLaunched: app.lastLaunched)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                } header: { Text("Shared apps in LiveContainer") } footer: {
                    Text("In LiveContainer, open a game's settings and choose Convert to Shared App. It then shows up here with its icon, and nxnative games are added to the shelf by themselves.")
                }

                Section {
                    HStack {
                        TextField("Bundle identifier", text: $bundleID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                        Button("Paste") { bundleID = UIPasteboard.general.string ?? bundleID }
                    }
                    TextField("Name (optional)", text: $name)
                    Button("Add to shelf") {
                        library.addManual(bundleID: bundleID, name: name)
                        bundleID = ""; name = ""
                        dismiss()
                    }
                    .disabled(bundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("Add without moving the game") } footer: {
                    Text("Your games can stay where they are. In LiveContainer, open the game's settings and copy its Bundle Identifier (the top row), then paste it here.")
                }

                Section {
                    Picker("Kind", selection: $storeKind) {
                        ForEach(OtherGameInfo.Kind.allCases) { Text($0.label).tag($0) }
                    }
                    TextField("Game name", text: $storeName)
                    HStack {
                        TextField("Shortcut name or link", text: $storeShortcut)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Paste") { storeShortcut = UIPasteboard.general.string ?? storeShortcut }
                    }
                    if storeKind == .appStore {
                        HStack {
                            TextField("App Store link (optional)", text: $storeLink)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Paste") { storeLink = UIPasteboard.general.string ?? storeLink }
                        }
                    }
                    Button("Add to shelf") {
                        library.addStoreApp(name: storeName, shortcut: storeShortcut, storeLink: storeLink, kind: storeKind)
                        storeName = ""; storeShortcut = ""; storeLink = ""
                        dismiss()
                    }
                    .disabled(storeName.trimmingCharacters(in: .whitespaces).isEmpty
                              || storeShortcut.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: { Text("App Store, PSP and other games") } footer: {
                    Text("For games outside LiveContainer. Paste a link that opens the game (an emulator's deep link, for example) and Den opens it straight away. Or make a shortcut with one action, Open App, set to the game, and type its exact name here. App Store games: the App Store link (Share, then Copy Link) makes the art match exactly. PSP games: Den finds box art and screenshots from libretro's free picture library, and the description on Wikipedia, by the game's full English title. Other: Wikipedia only.")
                }
            }
            .navigationTitle("Add a game")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { shared = library.syncShared(autoAddGames: false) }
        }
    }
}
