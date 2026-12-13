import WidgetKit
import SwiftUI
import UIKit

struct DenEntry: TimelineEntry {
    let date: Date
    let snap: WidgetSnapshot?
}

struct DenProvider: TimelineProvider {
    func placeholder(in context: Context) -> DenEntry { DenEntry(date: Date(), snap: nil) }
    func getSnapshot(in context: Context, completion: @escaping (DenEntry) -> Void) {
        completion(DenEntry(date: Date(), snap: WidgetSnapshot.load()))
    }
    /// One entry and no schedule: Den asks for a reload only when something changed, so the widget
    /// never wakes up by itself (kind to the battery).
    func getTimeline(in context: Context, completion: @escaping (Timeline<DenEntry>) -> Void) {
        completion(Timeline(entries: [DenEntry(date: Date(), snap: WidgetSnapshot.load())], policy: .never))
    }
}

private let amber = Color(red: 0.98, green: 0.72, blue: 0.30)

private func image(_ file: String?) -> UIImage? {
    guard let file, let f = WidgetSnapshot.folder() else { return nil }
    return UIImage(contentsOfFile: f.appendingPathComponent(file).path)
}

private func playURL(_ g: WidgetGame) -> URL {
    var c = URLComponents(); c.scheme = "den"; c.host = "play"
    c.queryItems = [URLQueryItem(name: "id", value: g.id)]
    return c.url ?? URL(string: "den://open")!
}

struct DenWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: DenEntry

    var body: some View {
        let snap = entry.snap
        let hero = snap?.games.first
        ZStack(alignment: .bottomLeading) {
            if let img = image(hero?.art) ?? image(hero?.icon) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            content(snap, hero)
                .padding(family == .systemSmall ? 12 : 16)
        }
        .widgetURL(URL(string: "den://open"))
        .containerBackground(for: .widget) { Color.black }
    }

    @ViewBuilder private func content(_ snap: WidgetSnapshot?, _ hero: WidgetGame?) -> some View {
        if let hero {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Den").font(.system(.caption, design: .rounded).weight(.heavy)).foregroundStyle(amber)
                    Spacer()
                    if let n = snap?.attention, n > 0 {
                        Label("\(n)", systemImage: "bell.badge.fill")
                            .font(.system(.caption, design: .rounded).weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(amber, in: Capsule())
                    }
                }
                Spacer(minLength: 0)
                if family != .systemSmall {
                    Link(destination: playURL(hero)) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                            Text("Continue \(hero.name)").lineLimit(1)
                        }
                        .font(.system(family == .systemExtraLarge ? .title3 : .subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(amber, in: Capsule())
                    }
                } else {
                    Text(hero.name).font(.system(.subheadline, design: .rounded).weight(.bold)).foregroundStyle(.white).lineLimit(2)
                }
                if family == .systemLarge || family == .systemExtraLarge, let games = snap?.games, games.count > 1 {
                    recentRow(Array(games.dropFirst().prefix(family == .systemExtraLarge ? 6 : 4)))
                }
                Text(totalLine(snap))
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Den").font(.system(.headline, design: .rounded).weight(.heavy)).foregroundStyle(amber)
                Text("Open Den once and your games show up here.")
                    .font(.system(.caption, design: .rounded)).foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private func recentRow(_ games: [WidgetGame]) -> some View {
        let size: CGFloat = family == .systemExtraLarge ? 78 : 56
        return HStack(spacing: 10) {
            ForEach(games, id: \.self) { g in
                Link(destination: playURL(g)) {
                    Group {
                        if let img = image(g.icon) ?? image(g.art) {
                            Image(uiImage: img).resizable().scaledToFill()
                        } else {
                            Color.white.opacity(0.15).overlay(Text(String(g.name.prefix(1))).foregroundStyle(.white))
                        }
                    }
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 1))
                }
            }
        }
    }

    private func totalLine(_ snap: WidgetSnapshot?) -> String {
        guard let s = snap else { return "" }
        return s.totalSeconds > 0 ? "\(WidgetSnapshot.durationText(s.totalSeconds)) played in all" : "Nothing played yet"
    }
}

struct DenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DenWidget", provider: DenProvider()) { entry in
            DenWidgetView(entry: entry)
        }
        .configurationDisplayName("Den")
        .description("Your last game up front, your recent games, and your playtime. Tap a game to play it.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

@main
struct DenWidgets: WidgetBundle {
    var body: some Widget { DenWidget() }
}
