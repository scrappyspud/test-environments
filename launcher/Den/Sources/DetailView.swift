import SwiftUI
import PhotosUI

struct DetailView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var controller: ControllerInput
    @EnvironmentObject var drive: GameDrive
    @State private var linking = false
    @State private var linkError: String?
    @Environment(\.dismiss) private var dismiss
    var gameID: String
    @Binding var sheet: DenSheet?
    @State private var editingID = ""
    @State private var editingName = ""
    @State private var editingShortcut = ""
    @State private var editingLink = ""
    @State private var editingKind: OtherGameInfo.Kind = .appStore
    @State private var showEdit = false
    @State private var pad: String? = "play"     // what the controller has selected
    @State private var removeArmed = false
    @State private var showGameSettings = false
    @State private var shareURL: URL?
    @State private var artItem: PhotosPickerItem?
    @State private var config = DenGameConfig()
    @State private var configError: String?
    @ObservedObject private var cloud = CloudSaves.shared

    var body: some View {
        if let game = library.games.first(where: { $0.id == gameID }) {
            ZStack(alignment: .topTrailing) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            banner(game).id("top")
                            header(game)
                            if !game.isStoreApp || game.linkKind != .appStore {
                                driveCard(game)
                            }
                            if !game.isStoreApp {
                                gameCard(game)
                            }
                            yourTime(game)
                            about(game)
                            screenshots(game)
                            manage(game)
                        }
                        .padding(.bottom, 40)
                    }
                    .onChange(of: pad) { _, id in
                        guard let id else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(id == "play" ? "top" : id, anchor: id == "play" ? .top : .center)
                        }
                    }
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .padding(18)
                .accessibilityLabel("Close")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Backdrop(bannerURL: game.heroURL) }
            .sheet(isPresented: $showEdit) { editSheet(game) }
            .sheet(item: Binding(get: { shareURL.map { SharedFile(url: $0) } }, set: { shareURL = $0?.url })) { f in
                ShareSheet(items: [f.url])
            }
            .sheet(isPresented: $showGameSettings, onDismiss: { config = GameConfig.read(game) }) {
                GameSettingsView(game: game).environmentObject(controller)
            }
            .onAppear {
                controller.push("details") { handlePad($0) }
                config = GameConfig.read(game)
            }
            .onDisappear { controller.pop("details") }
        } else {
            Text("This game is no longer on the shelf.").padding()
        }
    }

    private func banner(_ g: Game) -> some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle().fill(Theme.bottom)
            RemoteImage(url: g.heroURL)
            LinearGradient(colors: [.clear, Theme.bottom.opacity(0.9)], startPoint: .center, endPoint: .bottom)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 300)
        .clipped()
    }

    private func header(_ g: Game) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            GameArt(game: g)
                .frame(width: 120, height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.ink, lineWidth: 3))
                .shadow(radius: 12, y: 6)
                .saturation(playLock(g, drive) != nil ? 0.2 : 1)
                .onTapGesture { if library.launch(g) { dismiss() } }   // tapping the art plays too (launch() refuses when locked)
            VStack(alignment: .leading, spacing: 8) {
                Text(g.displayName).font(Theme.rounded(32, .bold)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(subtitle(g)).font(Theme.rounded(16, .medium)).foregroundStyle(Theme.inkSoft)
                let lock = playLock(g, drive)
                Button { if library.launch(g) { dismiss() } } label: {
                    HStack(spacing: 8) {
                        if lock != nil { Image(systemName: "lock.fill") }
                        else if controller.connected { ButtonGlyph(letter: "A", dark: true) } else { Image(systemName: "play.fill") }
                        Text(lock ?? "Play")
                    }
                        .font(Theme.rounded(18, .bold)).foregroundStyle(lock != nil ? Theme.inkSoft : Theme.accentInk)
                        .padding(.horizontal, 24).padding(.vertical, 10)
                        .background(lock != nil ? Color.white.opacity(0.10) : Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(lock != nil)
                .padRing(ring("play"))
                .id("play")
            }
            Spacer()
        }
        .padding(.horizontal, 28)
        .padding(.top, -80)
    }

    private func subtitle(_ g: Game) -> String {
        var parts: [String] = []
        if let p = g.meta?.publisher { parts.append(p) }
        if let r = g.meta?.releaseText { parts.append(r) }
        if let n = g.meta?.players { parts.append(n == 1 ? "1 player" : "Up to \(n) players") }
        if !(g.meta?.categories.isEmpty ?? true) { parts.append(g.meta!.categories.prefix(3).joined(separator: ", ")) }
        return parts.isEmpty ? "No details yet" : parts.joined(separator: "  ·  ")
    }

    private func yourTime(_ g: Game) -> some View {
        let s = library.sessions(for: g.id)
        let total = s.reduce(0) { $0 + $1.duration }
        let longest = s.map(\.duration).max() ?? 0
        let avg = s.isEmpty ? 0 : total / Double(s.count)
        let first = s.map(\.start).min()
        return Card {
            VStack(alignment: .leading, spacing: 14) {
                Text("Your time").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    StatBox(title: "Total", value: total > 0 ? Stats.durationText(total) : "None yet")
                    StatBox(title: "Sessions", value: "\(s.count)")
                    StatBox(title: "Longest", value: longest > 0 ? Stats.durationText(longest) : "None yet")
                    StatBox(title: "Average", value: avg > 0 ? Stats.durationText(avg) : "None yet")
                    StatBox(title: "Last played", value: Stats.relative(library.lastPlayed(g.id)))
                    StatBox(title: "First played", value: first.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Not yet")
                }
                if let fun = Stats.funComparison(total) {
                    Text(fun).font(Theme.rounded(15, .medium)).foregroundStyle(Theme.accent)
                }
            }
        }
        .padding(.horizontal, 28)
    }

    @ViewBuilder private func about(_ g: Game) -> some View {
        if let text = g.meta?.summary {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("About").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink)
                    if let intro = g.meta?.intro {
                        Text(intro).font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.ink)
                    }
                    Text(text).font(Theme.rounded(16)).foregroundStyle(Theme.inkSoft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 28)
        } else if library.fetchingIDs.contains(g.id) {
            HStack { ProgressView(); Text("Fetching details…").foregroundStyle(Theme.inkSoft) }
                .padding(.horizontal, 28)
        }
    }

    @ViewBuilder private func screenshots(_ g: Game) -> some View {
        if let shots = g.meta?.screenshots, !shots.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Screenshots").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink).padding(.horizontal, 28)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(shots, id: \.self) { url in
                            RemoteImage(url: url)
                                .frame(width: 400, height: 225)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 28)
                }
            }
        }
    }

    private func driveCard(_ g: Game) -> some View {
        let r = drive.readiness(for: g)
        let img = drive.image(for: g)
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(r.label, systemImage: r.icon)
                        .font(Theme.rounded(18, .bold))
                        .foregroundStyle(r.blocks ? Color(red: 0.98, green: 0.6, blue: 0.5) : Theme.ink)
                    Spacer()
                    Toggle("Needs Game Drive", isOn: Binding(
                        get: { g.needsDrive ?? (g.titleID != nil) },
                        set: { v in library.update(g.id) { $0.needsDrive = v } }
                    ))
                    .fixedSize()
                    .font(Theme.rounded(15, .medium))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .padRing(ring("needsDrive"), cornerRadius: 12)
                    .id("needsDrive")
                }
                if let img {
                    Text("Game file: \(img.path)  ·  \(ByteCountFormatter.string(fromByteCount: img.size, countStyle: .file))\(img.sidecar != nil ? "  ·  has its ID file" : "")")
                        .font(.footnote.monospaced()).foregroundStyle(Theme.inkSoft)
                }
                if drive.isConnected {
                    HStack(spacing: 10) {
                        Button { linking.toggle() } label: { Label(img == nil ? "Link game file" : "Change game file", systemImage: "link") }
                            .padRing(ring("link"), cornerRadius: 10).id("link")
                        if drive.links[g.id] != nil {
                            Button(role: .destructive) { drive.unlink(g) } label: { Label("Unlink", systemImage: "link.badge.plus") }
                                .padRing(ring("unlink"), cornerRadius: 10).id("unlink")
                        }
                    }
                    .buttonStyle(.bordered)
                    if linking {
                        let imgs = drive.unlinkedImages(excluding: g)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(imgs.isEmpty ? "No other game files on the drive." : "Which file is this game's? Den remembers its fingerprint and only lets the game start when that exact file is on the drive.")
                                .font(.footnote).foregroundStyle(Theme.inkSoft)
                            ForEach(Array(imgs.enumerated()), id: \.element.id) { i, im in
                                Button { pick(im, g) } label: {
                                    Label("\(im.path)  (\(ByteCountFormatter.string(fromByteCount: im.size, countStyle: .file)))", systemImage: "doc")
                                }
                                .padRing(ring("pick-\(i)"), cornerRadius: 10).id("pick-\(i)")
                            }
                            Button("Cancel") { linking = false }
                                .padRing(ring("pick-cancel"), cornerRadius: 10).id("pick-cancel")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if let linkError { Text(linkError).font(.footnote).foregroundStyle(.red) }
                if g.fromDrive == true {
                    Text("Added from your Game Drive. If Play only opens LiveContainer, this game isn't installed there yet.")
                        .font(.footnote).foregroundStyle(Theme.inkSoft)
                }
            }
        }
        .padding(.horizontal, 28)
    }

    private func gameCard(_ g: Game) -> some View {
        let reachable = GameConfig.isReachable(g)
        let cs = cloud.info(titleID: g.titleID)
        let _ = cloud.revision
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Game settings and cloud save").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink)
                if reachable {
                    HStack {
                        Toggle("Skip nxnative's settings screen", isOn: Binding(
                            get: { config.skipScreen },
                            set: { config.skipScreen = $0; configError = GameConfig.write(config, for: g) }))
                            .font(Theme.rounded(16, .medium))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .padRing(ring("skipScreen"), cornerRadius: 12)
                            .id("skipScreen")
                    }
                    HStack(spacing: 10) {
                        Button { showGameSettings = true } label: {
                            Label(config.values.isEmpty ? "Game settings" : "Game settings (\(config.values.count) set in Den)", systemImage: "slider.horizontal.3")
                        }
                        .buttonStyle(.bordered)
                        .padRing(ring("gameSettings"), cornerRadius: 10).id("gameSettings")
                        Button { shareLog(g) } label: { Label("Share log", systemImage: "doc.text") }
                            .buttonStyle(.bordered)
                            .padRing(ring("shareLog"), cornerRadius: 10).id("shareLog")
                    }
                } else {
                    Text("To change this game's settings from Den, make it a shared app: in LiveContainer, open the game's settings and choose Convert to Shared App. Its save moves with it.")
                        .font(.footnote).foregroundStyle(Theme.inkSoft)
                }
                if let configError { Text(configError).font(.footnote).foregroundStyle(.red) }
                Label(cloudText(cs), systemImage: cs == nil ? "icloud.slash" : "icloud")
                    .font(Theme.rounded(15, .medium))
                    .foregroundStyle(cs == nil ? Theme.inkSoft : Theme.ink)
            }
        }
        .padding(.horizontal, 28)
    }

    /// Saves a picked picture (downsized) as the game's art, or removes it.
    private func setArt(_ img: UIImage?, for g: Game) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Art", isDirectory: true)
        if let old = g.customArt { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old)) }
        guard let img else { library.update(g.id) { $0.customArt = nil }; return }
        let scale = min(1, 1600 / max(img.size.width, 1))
        let size = CGSize(width: (img.size.width * scale).rounded(), height: (img.size.height * scale).rounded())
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.85) else { return }
        let name = "\(UUID().uuidString).jpg"
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
            library.update(g.id) { $0.customArt = name }
        } catch {
            configError = "Couldn't save the picture: \(error.localizedDescription)"
        }
    }

    private func shareLog(_ g: Game) {
        if let u = LogMirror.latest(g) { shareURL = u }
        else { configError = "No log yet. The game writes one the first time it runs." }
    }

    private func cloudText(_ cs: CloudSaveInfo?) -> String {
        guard cloud.isSetUp else { return "Cloud save: pick nxnative's cloud folder in Den's Settings to see it here." }
        guard let cs else { return "Cloud save: none for this game yet." }
        if cs.notDownloaded { return "Cloud save: in iCloud, downloading to this iPad." }
        let when = Stats.relative(cs.saved)
        return cs.device.isEmpty ? "Cloud save: sent \(when)" : "Cloud save: sent \(when) from \(cs.device)"
    }

    private func pick(_ im: DriveImage, _ g: Game) {
        linking = false
        if controller.connected { pad = "link" }
        Task { linkError = await drive.link(im, to: g) }
    }

    // MARK: controller

    private func ring(_ id: String) -> Bool { controller.connected && pad == id }

    /// Everything the controller can select on this page, top to bottom.
    private func padItems(_ g: Game) -> [String] {
        if g.isStoreApp && g.linkKind == .appStore { return ["play", "refresh", "pin", "remove"] }
        var items = ["play", "needsDrive"]
        if drive.isConnected {
            items.append("link")
            if drive.links[g.id] != nil { items.append("unlink") }
            if linking {
                items += drive.unlinkedImages(excluding: g).indices.map { "pick-\($0)" }
                items.append("pick-cancel")
            }
        }
        if !g.isStoreApp && GameConfig.isReachable(g) { items += ["skipScreen", "gameSettings", "shareLog"] }
        items += ["refresh", "pin", "remove"]
        return items
    }

    private func handlePad(_ e: ControllerInput.Event) {
        guard let g = library.games.first(where: { $0.id == gameID }) else { dismiss(); return }
        switch e {
        case .b:
            if showEdit { showEdit = false }
            else if showGameSettings { showGameSettings = false }
            else if shareURL != nil { shareURL = nil }
            else if linking { linking = false; pad = "link" }
            else { dismiss() }
        case .menu:
            if library.launch(g) { dismiss() }
        case .up, .left: pad = PadNav.step(padItems(g), from: pad, by: -1)
        case .down, .right: pad = PadNav.step(padItems(g), from: pad, by: 1)
        case .a:
            UISound.select.play()
            switch pad ?? "play" {
            case "play": if library.launch(g) { dismiss() }
            case "needsDrive":
                let now = g.needsDrive ?? (g.titleID != nil)
                library.update(g.id) { $0.needsDrive = !now }
            case "link": linking.toggle()
            case "unlink": drive.unlink(g); pad = "link"
            case "pick-cancel": linking = false; pad = "link"
            case "refresh": Task { await library.fetchInfo(for: g.id, force: true) }
            case "skipScreen":
                config.skipScreen.toggle()
                configError = GameConfig.write(config, for: g)
            case "gameSettings": showGameSettings = true
            case "shareLog": shareLog(g)
            case "remove": removeTapped(g)
            case "pin": library.togglePin(g.id)
            case let p where p.hasPrefix("pick-"):
                let imgs = drive.unlinkedImages(excluding: g)
                if let i = Int(p.dropFirst(5)), imgs.indices.contains(i) { pick(imgs[i], g) }
            default: break
            }
        default: break
        }
    }

    /// Removing needs two presses, so a stray tap or A can't take a game off the shelf.
    private func removeTapped(_ g: Game) {
        if removeArmed {
            library.remove(g.id); dismiss()
        } else {
            removeArmed = true
            Task {
                try? await Task.sleep(for: .seconds(3))
                removeArmed = false
            }
        }
    }

    private func manage(_ g: Game) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Manage").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink)
                HStack(spacing: 10) {
                    PhotosPicker(selection: $artItem, matching: .images) {
                        Label(g.customArt == nil ? "Choose art" : "Change art", systemImage: "photo")
                    }
                    if g.customArt != nil {
                        Button { setArt(nil, for: g) } label: { Label("Remove art", systemImage: "photo.badge.minus") }
                    }
                    Spacer()
                }
                .buttonStyle(.bordered)
                .onChange(of: artItem) { _, item in
                    guard let item else { return }
                    Task {
                        if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) { setArt(img, for: g) }
                        else { configError = "Couldn't read that picture." }
                        artItem = nil
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        Task { await library.fetchInfo(for: g.id, force: true) }
                    } label: { Label("Refresh details", systemImage: "arrow.clockwise") }
                    .padRing(ring("refresh"), cornerRadius: 10).id("refresh")
                    Button {
                        editingID = g.titleID ?? ""
                        editingName = g.customName ?? ""
                        editingShortcut = g.shortcut ?? ""
                        editingLink = g.storeID ?? ""
                        editingKind = g.linkKind
                        showEdit = true
                    } label: { Label(g.isStoreApp ? "Edit name or shortcut" : "Edit name or title ID", systemImage: "pencil") }
                    Spacer()
                    Button { library.togglePin(g.id) } label: {
                        Label(g.pinned == true ? "Unpin" : "Pin to the front", systemImage: g.pinned == true ? "pin.slash" : "pin")
                    }
                    .padRing(ring("pin"), cornerRadius: 10).id("pin")
                    Button(role: .destructive) {
                        removeTapped(g)
                    } label: { Label(removeArmed ? "Press again to remove" : "Remove", systemImage: "minus.circle") }
                    .padRing(ring("remove"), cornerRadius: 10).id("remove")
                }
                .buttonStyle(.bordered)
                Text(whereLine(g))
                    .font(.footnote.monospaced()).foregroundStyle(Theme.inkSoft)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 28)
    }

    private func whereLine(_ g: Game) -> String {
        if g.isStoreApp {
            let s = g.shortcut ?? ""
            return "\(g.linkKind.label)  ·  opens with " + (s.contains("://") ? "the link \(s)" : "the shortcut \"\(s)\"")
        }
        return "LiveContainer folder: \(g.id)\(g.isShared ? "  ·  shared" : "")"
    }

    private func editSheet(_ g: Game) -> some View {
        NavigationStack {
            Form {
                Section("Name on the shelf") {
                    TextField("Leave empty to use the fetched name", text: $editingName)
                }
                if g.isStoreApp {
                    Section {
                        TextField("Shortcut name or link", text: $editingShortcut)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: { Text("Opens with") } footer: {
                        Text("A link that opens the game, or the name of a shortcut (one Open App action) that opens it.")
                    }
                    Section {
                        Picker("Kind", selection: $editingKind) {
                            ForEach(OtherGameInfo.Kind.allCases) { Text($0.label).tag($0) }
                        }
                        if editingKind == .appStore {
                            TextField("App Store link or number", text: $editingLink)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                    } header: { Text("Art and details") } footer: {
                        Text("Used only to look up art and details on this iPad. For PSP and other games, the name above is what Den searches for.")
                    }
                } else {
                    Section {
                        TextField("16 characters, e.g. 0100ABCD12345000", text: $editingID)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                    } header: { Text("Title ID") } footer: {
                        Text("Used only to look up art and details on this iPad.")
                    }
                }
            }
            .navigationTitle("Edit")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showEdit = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let id = editingID.trimmingCharacters(in: .whitespaces).uppercased()
                        let name = editingName.trimmingCharacters(in: .whitespaces)
                        let shortcut = editingShortcut.trimmingCharacters(in: .whitespaces)
                        let link = editingLink
                        library.update(g.id) {
                            $0.customName = name.isEmpty ? nil : name
                            if $0.isStoreApp {
                                if !shortcut.isEmpty { $0.shortcut = shortcut }
                                $0.infoKind = editingKind.rawValue
                                $0.storeID = editingKind == .appStore ? AppStoreInfo.storeID(from: link) : nil
                            } else {
                                $0.titleID = id.isEmpty ? nil : id
                            }
                        }
                        showEdit = false
                        Task { await library.fetchInfo(for: g.id, force: true) }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct StatBox: View {
    var title: String
    var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(Theme.rounded(13, .semibold)).foregroundStyle(Theme.inkSoft)
            Text(value).font(Theme.rounded(19, .bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct SharedFile: Identifiable { let url: URL; var id: String { url.path } }
