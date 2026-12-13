import SwiftUI
import Charts

struct StatsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var controller: ControllerInput
    @Environment(\.dismiss) private var dismiss
    @State private var section = 0     // controller up/down scrolls section by section

    var body: some View {
        let all = library.sessions
        let total = all.reduce(0) { $0 + $1.duration }
        let days = Stats.dailyTotals(all, days: 14)
        let ranked: [RankItem] = library.games
            .map { RankItem(game: $0, time: library.totalTime($0.id)) }
            .filter { $0.time > 0 }
            .sorted { $0.time > $1.time }
        let top = ranked.first?.time ?? 1

        ZStack(alignment: .topTrailing) {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(playerTitle)
                        .font(Theme.rounded(34, .bold)).foregroundStyle(Theme.ink)
                        .padding(.top, 30)
                        .id(0)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                        StatBox(title: "All-time", value: total > 0 ? Stats.durationText(total) : "None yet")
                        StatBox(title: "Sessions", value: "\(all.count)")
                        StatBox(title: "Current streak", value: "\(Stats.streak(all)) days")
                        StatBox(title: "Best streak", value: "\(Stats.bestStreak(all)) days")
                        StatBox(title: "Longest session", value: (all.map(\.duration).max()).map { Stats.durationText($0) } ?? "None yet")
                        StatBox(title: "After 10 pm", value: "\(Int((Stats.nightOwlShare(all) * 100).rounded()))%")
                    }

                    if let fun = Stats.funComparison(total) {
                        Text(fun).font(Theme.rounded(17, .semibold)).foregroundStyle(Theme.accent)
                    }

                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Last 14 days").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink)
                            Chart(days) { d in
                                BarMark(x: .value("Day", d.day, unit: .day), y: .value("Minutes", d.minutes))
                                    .foregroundStyle(Calendar.current.isDateInToday(d.day) ? Theme.accent : Theme.ink.opacity(0.6))
                                    .cornerRadius(5)
                            }
                            .chartXAxis {
                                AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                                    AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Theme.inkSoft)
                                }
                            }
                            .chartYAxis {
                                AxisMarks { v in
                                    AxisGridLine().foregroundStyle(Color.white.opacity(0.12))
                                    AxisValueLabel {
                                        if let m = v.as(Double.self) { Text("\(Int(m))m").foregroundStyle(Theme.inkSoft) }
                                    }
                                }
                            }
                            .frame(height: 200)
                        }
                    }
                    .id(1)

                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Most played").font(Theme.rounded(20, .bold)).foregroundStyle(Theme.ink)
                            if ranked.isEmpty {
                                Text("Play something from the shelf and it shows up here.")
                                    .font(Theme.rounded(16)).foregroundStyle(Theme.inkSoft)
                            }
                            ForEach(ranked) { item in
                                RankRow(game: item.game, time: item.time, share: item.time / top)
                            }
                        }
                    }
                    .id(2)

                    Text("Playtime is counted from when you press Play in Den until you come back to Den, or until LiveContainer closes if auto-stop is set up in Settings.")
                        .font(.footnote).foregroundStyle(Theme.inkSoft)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 40)
            }
            .onChange(of: section) { _, i in
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(i, anchor: .top) }
            }
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.ink)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(18)
            .accessibilityLabel("Close")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Backdrop(bannerURL: ranked.first?.game.heroURL) }
        .onAppear {
            controller.push("stats") { e in
                switch e {
                case .b, .menu: dismiss()
                case .up, .left: if section > 0 { section -= 1; UISound.move.play() }
                case .down, .right: if section < 2 { section += 1; UISound.move.play() }
                default: break
                }
            }
        }
        .onDisappear { controller.pop("stats") }
    }
}

private var playerTitle: String {
    if let n = Stats.playerName { return "\(n)'s stats" }
    return "Your stats"
}

struct RankItem: Identifiable {
    var game: Game
    var time: TimeInterval
    var id: String { game.id }
}

struct RankRow: View {
    var game: Game
    var time: TimeInterval
    var share: Double
    var body: some View {
        HStack(spacing: 14) {
            GameArt(game: game)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(game.displayName).font(Theme.rounded(16, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer()
                    Text(Stats.durationText(time)).font(Theme.rounded(15, .medium)).foregroundStyle(Theme.inkSoft)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule().fill(Theme.accent).frame(width: max(8, geo.size.width * share))
                    }
                }
                .frame(height: 8)
            }
        }
    }
}
