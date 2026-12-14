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

extension View {
    /// Dark frosted capsule behind a group of header items.
    func glassBar() -> some View {
        self
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Color.black.opacity(0.42), in: Capsule())
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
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
            if let url = game.customArtURL {
                RemoteImage(url: url)
            } else if let url = game.meta?.iconURL {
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

extension ImageCache {
    /// Average brightness (0 to 1) of the top quarter of a picture, where the top bar sits.
    static func topBrightness(_ image: UIImage) -> Double? {
        guard let cg = image.cgImage else { return nil }
        let band = CGRect(x: 0, y: 0, width: cg.width, height: max(1, cg.height / 4))
        guard let top = cg.cropping(to: band) else { return nil }
        let w = 16, h = 4
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(top, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var sum = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            sum += 0.2126 * Double(px[i]) + 0.7152 * Double(px[i + 1]) + 0.0722 * Double(px[i + 2])
        }
        return sum / Double(w * h) / 255
    }
}


// MARK: - Controller focus

/// A console-style ring around whatever the controller has selected.
struct PadRing: ViewModifier {
    var on: Bool
    var shape: AnyShape
    func body(content: Content) -> some View {
        content
            .overlay(shape.stroke(Color.white, lineWidth: on ? 3 : 0).padding(-4))
            .scaleEffect(on ? 1.06 : 1)
            .shadow(color: on ? Color.white.opacity(0.35) : .clear, radius: 10)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: on)
    }
}

extension View {
    func padRing(_ on: Bool, cornerRadius: CGFloat? = nil) -> some View {
        modifier(PadRing(on: on, shape: cornerRadius.map { AnyShape(RoundedRectangle(cornerRadius: $0, style: .continuous)) } ?? AnyShape(Capsule())))
    }
}

/// Moves a controller selection through a list of item ids.
enum PadNav {
    static func step(_ items: [String], from current: String?, by d: Int) -> String? {
        guard !items.isEmpty else { return nil }
        guard let c = current, let i = items.firstIndex(of: c) else { return items.first }
        let n = min(max(i + d, 0), items.count - 1)
        if n != i { UISound.move.play() }
        return items[n]
    }
}

extension View {
    /// Highlights a Settings row when the controller has it selected.
    func padRow(_ id: String, _ pad: String?, _ controller: ControllerInput) -> some View {
        self
            .listRowBackground((controller.connected && pad == id) ? Theme.accent.opacity(0.28) : nil)
            .id(id)
    }
}
