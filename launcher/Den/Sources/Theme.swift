import SwiftUI
import UIKit

enum Theme {
    static let top = Color(red: 0.36, green: 0.39, blue: 0.48)      // soft slate
    static let bottom = Color(red: 0.23, green: 0.25, blue: 0.32)   // deeper slate
    static let accent = Color(red: 0.95, green: 0.71, blue: 0.43)   // warm amber
    static let accentInk = Color(red: 0.24, green: 0.17, blue: 0.08)
    static let ink = Color(red: 0.97, green: 0.96, blue: 0.93)
    static let inkSoft = Color(red: 0.97, green: 0.96, blue: 0.93).opacity(0.72)
    static let card = Color.white.opacity(0.10)
    static let cardStroke = Color.white.opacity(0.14)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.cardStroke, lineWidth: 1))
    }
}

struct Pill: View {
    var icon: String
    var text: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            Text(text).font(Theme.rounded(15, .medium))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 13).padding(.vertical, 8)
        // dark frosted backing so the text reads on bright banners too
        .background(Color.black.opacity(0.5), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }
}

/// Small on-disk image cache so art shows up offline after the first look.
enum ImageCache {
    private static let memory = NSCache<NSString, UIImage>()
    private static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("art", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static func key(_ url: URL) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in url.absoluteString.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    static func cached(_ url: URL) -> UIImage? {
        let k = key(url)
        if let m = memory.object(forKey: k as NSString) { return m }
        if let img = UIImage(contentsOfFile: dir.appendingPathComponent(k).path) {
            memory.setObject(img, forKey: k as NSString)
            return img
        }
        return nil
    }

    static func load(_ url: URL) async -> UIImage? {
        if let c = cached(url) { return c }
        guard let result = try? await URLSession.shared.data(from: url) else { return nil }
        let data = result.0
        if let http = result.1 as? HTTPURLResponse, http.statusCode != 200 { return nil }
        guard let img = UIImage(data: data) else { return nil }
        let k = key(url)
        try? data.write(to: dir.appendingPathComponent(k))
        memory.setObject(img, forKey: k as NSString)
        return img
    }

    static func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: dir)
    }
}

struct RemoteImage: View {
    var url: String?
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    // The image is drawn in an overlay of an empty view, so a wide picture filling its space
    // can never make the view (and the screen around it) larger than what it was given.
    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: url) {
            guard let s = url, let u = URL(string: s) else { image = nil; return }
            if let c = ImageCache.cached(u) { image = c; return }
            let loaded = await ImageCache.load(u)
            withAnimation(.easeOut(duration: 0.25)) { image = loaded }
            }
    }
}

/// A game's square art: LiveContainer's icon for shared games, else the fetched icon, else a monogram.
struct GameArt: View {
    var game: Game
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.top.opacity(0.9), Theme.bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(String(game.displayName.prefix(1)).uppercased())
                .font(Theme.rounded(56, .heavy))
                .foregroundStyle(Theme.ink.opacity(0.5))
            if let url = game.meta?.iconURL {
                RemoteImage(url: url)
            } else if game.isShared, let icon = LCBridge.icon(for: game.id) {
                Color.clear.overlay { Image(uiImage: icon).resizable().scaledToFill() }.clipped()
            }
        }
    }
}

/// The blurred, tinted backdrop taken from the focused game's banner.
struct Backdrop: View {
    var bannerURL: String?
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.top, Theme.bottom], startPoint: .top, endPoint: .bottom)
            if let bannerURL {
                RemoteImage(url: bannerURL)
                    .blur(radius: 36)
                    .opacity(0.55)
                    .scaleEffect(1.15)
                    .id(bannerURL)
                    .transition(.opacity)
            }
            LinearGradient(colors: [Theme.top.opacity(0.25), Theme.bottom.opacity(0.85)], startPoint: .top, endPoint: .bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: bannerURL)
    }
}
