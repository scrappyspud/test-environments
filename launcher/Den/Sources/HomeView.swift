import SwiftUI
import Charts

enum DenSheet: Identifiable, Equatable {
    case details(String), stats, settings, add, attention
    var isCover: Bool {
        switch self { case .details, .stats: return true; default: return false }
    }
    var id: String {
        switch self {
        case .details(let g): return "details-\(g)"
        case .stats: return "stats"
        case .settings: return "settings"
        case .add: return "add"
        case .attention: return "attention"
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var controller: ControllerInput
    @EnvironmentObject var drive: GameDrive
    @State private var sheet: DenSheet?
    @State private var toast: String?
    @State private var padRow = 0        // 0 = shelf, 1 = buttons under it
    @State private var padAction = 0     // Play, Details, Sort, Needs you, Stats, Settings

    var body: some View {
        ZStack {
            if library.games.isEmpty {
                EmptyShelf(sheet: $sheet)
            } else {
                content
            }
            toastView
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack {
                Backdrop(bannerURL: library.focused?.heroURL)
                if !library.games.isEmpty { HeroBanner(slides: library.focused?.heroSlides ?? []) }
            }
        }
        // Details and stats cover the whole screen, console style; settings and adding stay as sheets.
        .fullScreenCover(item: coverBinding) { s in
            Group {
                switch s {
                case .details(let id): DetailView(gameID: id, sheet: $sheet)
                default: StatsView()
                }
            }
            .statusBarHidden(true)
            .environmentObject(library)
            .environmentObject(controller)
            .environmentObject(drive)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
        }
        .sheet(item: sheetBinding) { s in
            Group {
                switch s {
                case .add: AddGameView()
                case .attention:
                    AttentionView { item in
                        if item.opensSettings { sheet = .settings }
                        else if let id = item.gameID { library.focusedID = id; sheet = .details(id) }
                    }
                default: SettingsView()
                }
            }
            .environmentObject(library)
            .environmentObject(controller)
            .environmentObject(drive)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
        }
        .onAppear { controller.onEvent = handle }
        .statusBarHidden(true)   // Den shows its own time and battery
        .onAppear { library.importFromDrive(drive.titlesOnDrive) }
        .onChange(of: drive.titlesOnDrive) { _, titles in library.importFromDrive(titles) }
        .onChange(of: sheet) { old, new in
            if new == nil, old != nil { UISound.back.play() } else if new != nil, old == nil { UISound.select.play() }
        }
        .onChange(of: library.lastMessage) { _, msg in
            guard let msg else { return }
            withAnimation(.spring) { toast = msg }
            library.lastMessage = nil
            Task {
                try? await Task.sleep(for: .seconds(5))
                withAnimation(.easeOut) { if toast == msg { toast = nil } }
            }
        }
    }

    private var coverBinding: Binding<DenSheet?> {
        Binding(get: {
            switch sheet { case .details, .stats: return sheet; default: return nil }
        }, set: { new in
            if new == nil, sheet?.isCover == true { sheet = nil } else if let new { sheet = new }
        })
    }

    private var sheetBinding: Binding<DenSheet?> {
        Binding(get: {
            switch sheet { case .settings, .add, .attention: return sheet; default: return nil }
        }, set: { new in
            if new == nil, sheet?.isCover == false { sheet = nil } else if let new { sheet = new }
        })
    }

    private var content: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 700
            VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                TopBar(sheet: $sheet)
                Spacer(minLength: 0)
                if let g = library.focused {
                    Hero(game: g, compact: compact)
                }
                Shelf(tile: compact ? 130 : 176, sheet: $sheet)
                ActionRow(sheet: $sheet, pad: controller.connected && padRow == 1 ? padAction : nil)
                WeekStrip(compact: compact)
            }
            .padding(.horizontal, compact ? 18 : 40)
            .padding(.vertical, compact ? 14 : 26)
        }
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            VStack {
                Text(toast)
                    .font(Theme.rounded(16, .medium))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Theme.cardStroke))
                    .padding(.top, 18)
                    .onTapGesture { withAnimation { self.toast = nil } }
                Spacer()
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func handle(_ e: ControllerInput.Event) {
        if let open = sheet {
            switch (open, e) {
            case (_, .b):
                sheet = nil
            case (.details(let id), .a):
                // A on a game's page plays it, wherever the focus is
                if let g = library.games.first(where: { $0.id == id }), library.launch(g) {
                    sheet = nil
                }
            default:
                break
            }
            return
        }
        switch (e, padRow) {
        case (.up, _):
            if padRow != 0 { padRow = 0; UISound.move.play() }
        case (.down, _):
            if padRow != 1, !library.games.isEmpty { padRow = 1; UISound.move.play() }
        case (.left, 0): library.focus(offset: -1)
        case (.right, 0): library.focus(offset: 1)
        case (.left, _):
            if padAction > 0 { padAction -= 1; UISound.move.play() }
        case (.right, _):
            if padAction < 5 { padAction += 1; UISound.move.play() }
        case (.a, 1):
            switch padAction {
            case 0: if let g = library.focused { library.launch(g) }
            case 1: if let g = library.focused { sheet = .details(g.id) }
            case 2: library.cycleSort()
            case 3: sheet = .attention
            case 4: sheet = .stats
            default: sheet = .settings
            }
        case (.y, 0): if let g = library.focused { library.togglePin(g.id) }
        case (.a, _), (.x, _), (.y, _): if let g = library.focused { sheet = .details(g.id) }
        case (.menu, _): sheet = .stats
        default: break
        }
    }
}

// MARK: - Top bar

struct TopBar: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var controller: ControllerInput
    @Binding var sheet: DenSheet?
    @AppStorage("den.playerName") private var playerName = ""   // redraws the greeting when it changes

    private let ink = Theme.ink
    private var inkSoft: Color { ink.opacity(0.8) }

    // Both groups sit on dark frosted glass, so they read on any art, however busy.
    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 12) {
                Text("Den")
                    .font(Theme.rounded(24, .heavy))
                    .foregroundStyle(ink)
                Text(greeting)
                    .font(Theme.rounded(16, .medium))
                    .foregroundStyle(inkSoft)
            }
            .glassBar()
            Spacer()
            HStack(spacing: 14) {
                DriveBadge(ink: ink)
                    .onTapGesture { sheet = .settings }
                if controller.connected {
                    Image(systemName: "gamecontroller.fill")
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("Controller connected")
                }
                TimelineView(.everyMinute) { ctx in
                    Text(ctx.date.formatted(date: .omitted, time: .shortened))
                        .font(Theme.rounded(16, .semibold))
                        .foregroundStyle(ink)
                        .monospacedDigit()
                }
                BatteryBadge(ink: inkSoft)
            }
            .glassBar()
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        switch h {
        case 5..<12: return Stats.addressed("Good morning")
        case 12..<17: return Stats.addressed("Good afternoon")
        case 17..<22: return Stats.addressed("Good evening")
        default: return Stats.addressed("Late one tonight")
        }
    }
}

struct BatteryBadge: View {
    var ink: Color
    @State private var level: Float = -1
    @State private var charging = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: charging ? "battery.100percent.bolt" : symbol)
            if level >= 0 { Text("\(Int(level * 100))%").monospacedDigit() }
        }
        .font(Theme.rounded(15, .medium))
        .foregroundStyle(ink)
        .onAppear(perform: read)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in read() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in read() }
    }
    private var symbol: String {
        switch level {
        case ..<0: return "battery.50percent"
        case ..<0.15: return "battery.0percent"
        case ..<0.4: return "battery.25percent"
        case ..<0.65: return "battery.50percent"
        case ..<0.9: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
    private func read() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        level = UIDevice.current.batteryLevel
        let s = UIDevice.current.batteryState
        charging = s == .charging || s == .full
    }
}

// MARK: - Hero

struct Hero: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var drive: GameDrive
    var game: Game
    var compact: Bool

    var body: some View {
        let total = library.totalTime(game.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Pill(icon: "hourglass", text: total > 0 ? Stats.durationText(total) : "Fresh on the shelf")
                Pill(icon: "clock.arrow.circlepath", text: Stats.relative(library.lastPlayed(game.id)))
                if let m = Stats.milestone(for: total) {
                    Pill(icon: "rosette", text: m)
                }
                let r = drive.readiness(for: game)
                if GameConfig.notInstalled(game) {
                    Pill(icon: "exclamationmark.triangle.fill", text: GameConfig.notInstalledText)
                } else if r != .notRequired {
                    Pill(icon: r.icon, text: r.label)
                }
                if library.fetchingIDs.contains(game.id) {
                    ProgressView().tint(Theme.ink).padding(.leading, 4)
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: game.id)
    }
}

// MARK: - Shelf

struct Shelf: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var drive: GameDrive
    var tile: CGFloat
    @Binding var sheet: DenSheet?
    private var inset: CGFloat { tile * 0.22 }   // the focused tile grows 10% and casts a glow

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: tile * 0.14) {
                    ForEach(library.shelf) { g in
                        ShelfTile(game: g, size: tile, focused: g.id == library.focused?.id,
                                  blocked: playLock(g, drive) != nil)
                            .id(g.id)
                            .onTapGesture {
                                if g.id == library.focused?.id {
                                    sheet = .details(g.id)
                                } else {
                                    UISound.move.play()
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { library.focusedID = g.id }
                                }
                            }
                            .contextMenu {
                                Button { library.launch(g) } label: { Label("Play", systemImage: "play.fill") }
                                Button { sheet = .details(g.id) } label: { Label("Details", systemImage: "info.circle") }
                                Button { library.togglePin(g.id) } label: {
                                    Label(g.pinned == true ? "Unpin" : "Pin to the front", systemImage: g.pinned == true ? "pin.slash" : "pin")
                                }
                                if library.sortMode == "custom" {
                                    Button { library.move(g.id, by: -1) } label: { Label("Move left", systemImage: "arrow.left") }
                                    Button { library.move(g.id, by: 1) } label: { Label("Move right", systemImage: "arrow.right") }
                                }
                                Button(role: .destructive) { library.remove(g.id) } label: { Label("Remove from Den", systemImage: "minus.circle") }
                            }
                    }
                    AddTile(size: tile) { sheet = .add }
                }
                .padding(.vertical, inset)
                .padding(.horizontal, inset)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -inset)
            .onChange(of: library.focusedID) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .frame(height: tile + inset * 2)
    }
}

/// The selected game's banner, sharp across the top of the screen and fading into the backdrop.
struct HeroBanner: View {
    var slides: [String]
    @State private var index = 0
    private var url: String? { slides.isEmpty ? nil : slides[index % slides.count] }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                if let url {
                    RemoteImage(url: url)
                        .frame(width: geo.size.width, height: geo.size.height * 0.64)
                        .mask(
                            LinearGradient(stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.5),
                                .init(color: .clear, location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                        )
                        .id(url)
                        .transition(.opacity)
                }
                // keeps the top bar readable over bright art
                LinearGradient(colors: [Color.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 170)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 1.2), value: url)
        // a new game starts on its banner, then fades through its screenshots every few seconds
        .task(id: slides) {
            index = 0
            guard slides.count > 1 else { return }
            while !Task.isCancelled {
                let next = slides[(index + 1) % slides.count]
                if let u = URL(string: next) { _ = await ImageCache.load(u) }   // ready before it fades in
                try? await Task.sleep(for: .seconds(7))
                if Task.isCancelled { return }
                if ProcessInfo.processInfo.isLowPowerModeEnabled { continue }   // hold still to save power
                index = (index + 1) % slides.count
            }
        }
    }
}

struct ShelfTile: View {
    var game: Game
    var size: CGFloat
    var focused: Bool
    var blocked: Bool = false

    var body: some View {
        GameArt(game: game)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                    .stroke(focused ? Theme.ink : Color.white.opacity(0.12), lineWidth: focused ? 4 : 1)
            )
            .shadow(color: focused ? Theme.accent.opacity(0.45) : .black.opacity(0.25), radius: focused ? 22 : 8, y: focused ? 10 : 4)
            .scaleEffect(focused ? 1.1 : 0.94)
            .saturation(blocked ? 0.25 : 1)
            .overlay(alignment: .topTrailing) {
                if blocked {
                    Image(systemName: "externaldrive.badge.xmark")
                        .font(.system(size: size * 0.11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(size * 0.05)
                        .background(Color.black.opacity(0.6), in: Circle())
                        .offset(x: size * 0.04, y: -size * 0.04)
                }
            }
            .overlay(alignment: .topLeading) {
                if game.pinned == true {
                    Image(systemName: "pin.fill")
                        .font(.system(size: size * 0.1, weight: .bold))
                        .foregroundStyle(Theme.accentInk)
                        .padding(size * 0.05)
                        .background(Theme.accent, in: Circle())
                        .offset(x: -size * 0.04, y: -size * 0.04)
                }
            }
            .opacity(focused ? 1 : 0.82)
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: focused)
            .animation(.easeInOut(duration: 0.3), value: blocked)
            .accessibilityLabel(game.displayName)
    }
}

struct AddTile: View {
    var size: CGFloat
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                Image(systemName: "plus")
                    .font(.system(size: size * 0.22, weight: .semibold))
                    .foregroundStyle(Theme.inkSoft)
            }
            .frame(width: size * 0.7, height: size * 0.7)
            .frame(width: size * 0.8, height: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a game")
    }
}

// MARK: - Actions

struct ActionRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var controller: ControllerInput
    @EnvironmentObject var drive: GameDrive
    @Binding var sheet: DenSheet?
    var pad: Int? = nil

    var body: some View {
        let lockText = library.focused.flatMap { playLock($0, drive) }
        let locked = lockText != nil
        HStack(spacing: 12) {
            Button {
                if let g = library.focused { library.launch(g) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: locked ? "lock.fill" : "play.fill")
                    Text(lockText ?? "Play")
                }
                .font(Theme.rounded(locked ? 17 : 20, .bold))
                .foregroundStyle(locked ? Theme.inkSoft : Theme.accentInk)
                .padding(.horizontal, 28).padding(.vertical, 13)
                .background(locked ? Color.white.opacity(0.10) : Theme.accent, in: Capsule())
                .shadow(color: locked ? .clear : Theme.accent.opacity(0.4), radius: 12, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .padRing(pad == 0)

            Button {
                if let g = library.focused { sheet = .details(g.id) }
            } label: {
                HStack(spacing: 8) {
                    if controller.connected && pad == nil { ButtonGlyph(letter: "A", dark: false) } else { Image(systemName: "info.circle") }
                    Text("Details")
                }
                .font(Theme.rounded(18, .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .padRing(pad == 1)

            Spacer()
            Menu {
                Picker("Sort the shelf", selection: $library.sortMode) {
                    ForEach(Library.sortModes, id: \.id) { m in Text(m.label).tag(m.id) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text(library.sortLabel)
                }
                .font(Theme.rounded(15, .semibold))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(height: 48)
                .background(Color.white.opacity(0.14), in: Capsule())
            }
            .padRing(pad == 2)
            let needs = Attention.items(library, drive).count
            RoundIcon(icon: needs > 0 ? "bell.badge.fill" : "bell", label: "Needs you") { sheet = .attention }
                .overlay(alignment: .topTrailing) {
                    if needs > 0 {
                        Text("\(needs)")
                            .font(Theme.rounded(12, .heavy)).foregroundStyle(Theme.accentInk)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Theme.accent, in: Circle())
                            .offset(x: 4, y: -4)
                    }
                }
                .padRing(pad == 3)
            RoundIcon(icon: "chart.bar.fill", label: "Stats") { sheet = .stats }
                .padRing(pad == 4)
            RoundIcon(icon: "gearshape.fill", label: "Settings") { sheet = .settings }
                .padRing(pad == 5)
        }
    }
}

struct ButtonGlyph: View {
    var letter: String
    var dark: Bool
    var body: some View {
        Text(letter)
            .font(Theme.rounded(13, .heavy))
            .frame(width: 22, height: 22)
            .foregroundStyle(dark ? Theme.accent : Theme.bottom)
            .background(dark ? Theme.accentInk : Theme.ink, in: Circle())
    }
}

struct RoundIcon: View {
    var icon: String
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 48, height: 48)
                .background(Color.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - This week

struct WeekStrip: View {
    @EnvironmentObject var library: Library
    var compact: Bool

    var body: some View {
        let week = Stats.dailyTotals(library.sessions, days: 7)
        let weekTotal = week.reduce(0) { $0 + $1.seconds }
        let streak = Stats.streak(library.sessions)
        Card(padding: 14) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("This week").font(Theme.rounded(14, .semibold)).foregroundStyle(Theme.inkSoft)
                    Text(weekTotal > 0 ? Stats.durationText(weekTotal) : "Nothing yet")
                        .font(Theme.rounded(22, .bold)).foregroundStyle(Theme.ink)
                }
                .frame(minWidth: 120, alignment: .leading)
                Chart(week) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Minutes", d.minutes))
                        .foregroundStyle(Calendar.current.isDateInToday(d.day) ? Theme.accent : Theme.ink.opacity(0.55))
                        .cornerRadius(4)
                }
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow)).foregroundStyle(Theme.inkSoft)
                    }
                }
                .frame(height: compact ? 54 : 64)
                if !compact {
                    VStack(alignment: .trailing, spacing: 4) {
                        Label("\(streak) day\(streak == 1 ? "" : "s")", systemImage: "flame.fill")
                            .font(Theme.rounded(18, .bold))
                            .foregroundStyle(streak > 0 ? Theme.accent : Theme.inkSoft)
                        Text("streak").font(Theme.rounded(13, .medium)).foregroundStyle(Theme.inkSoft)
                    }
                    .frame(minWidth: 90, alignment: .trailing)
                }
            }
        }
    }
}

// MARK: - Empty shelf

struct EmptyShelf: View {
    @Binding var sheet: DenSheet?
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text("Your shelf is empty")
                .font(Theme.rounded(32, .bold)).foregroundStyle(Theme.ink)
            Text("Add a game from LiveContainer and Den will fetch its art and details, then keep track of your playtime.")
                .font(Theme.rounded(17)).foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center).frame(maxWidth: 520)
            HStack(spacing: 12) {
                Button { sheet = .add } label: {
                    Label("Add a game", systemImage: "plus")
                        .font(Theme.rounded(19, .bold)).foregroundStyle(Theme.accentInk)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                        .background(Theme.accent, in: Capsule())
                }
                Button { sheet = .settings } label: {
                    Label("Settings", systemImage: "gearshape")
                        .font(Theme.rounded(17, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
            }
            .buttonStyle(.plain)
        }
        .padding(30)
    }
}
