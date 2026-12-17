import AppKit
import SwiftUI

// The texture is a small shared alpha tile. There is no per-row image cache
// or live noise generator, even when a list includes years of reminders.
private struct FiberNoise {
    var seed: UInt64
    mutating func sample() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 32) / 2147483648 - 1
    }
}

enum PaperRip {
    static let preference = "agenda.paperSound"
    static let volumeKey = "agenda.paperVolume"
    static let defaultVolume = 0.8
    static let duration = 0.30

    // Local CC0 recording, already faded and peak-limited. Keep one player,
    // and leave a little silence between gestures instead of restarting it.
    @MainActor private static let sound = Bundle.main.url(forResource: "PaperFlick", withExtension: "wav")
        .flatMap { NSSound(contentsOf: $0, byReference: false) }
    @MainActor private static var lastStart = -Double.infinity

    static func gain(_ volume: Double, elapsed: TimeInterval) -> Float {
        guard elapsed >= 0.32, volume.isFinite else { return 0 }
        return Float(min(1, max(0, volume)))
    }

    @MainActor static func play(volume: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        let level = gain(volume, elapsed: now - lastStart)
        guard level > 0, let sound, !sound.isPlaying else { return }
        sound.volume = level
        sound.currentTime = 0
        if sound.play() { lastStart = now }
    }
}

private enum PaperStock {
    static let tile: CGImage? = {
        let size = 192
        var rng = FiberNoise(seed: 9611)
        var pixels = [UInt8](repeating: 0, count: size * size)
        for i in pixels.indices {
            pixels[i] = UInt8(27 + rng.sample() * 26)
        }
        for _ in 0..<420 {
            let start = Int((rng.sample()+1) * Double(pixels.count) / 2)
            let slope = rng.sample() * 0.7
            for j in 0..<Int(5 + rng.sample()*4) {
                let p = start + j + Int(Double(j)*slope) * size
                pixels[(p + pixels.count) % pixels.count] = 85
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }()
}

private struct Sheet: View {
    @Environment(\.colorScheme) var mode
    let stub: Bool
    var body: some View {
        let dark = mode == .dark
        LinearGradient(colors: dark
            ? [Color(red: 0.229, green: 0.224, blue: 0.213), Color(red: 0.19, green: 0.185, blue: 0.176)]
            : [Color(red: 1, green: 0.998, blue: 0.986), Color(red: 0.994, green: 0.99, blue: 0.974)],
            startPoint: .top, endPoint: .bottom)
            .overlay {
                if let tile = PaperStock.tile {
                    Image(decorative: tile, scale: 2).resizable(resizingMode: .tile)
                        .opacity(dark ? 0.085 : 0.045).blendMode(dark ? .screen : .multiply)
                }
            }
            .overlay { if stub { Color.accentColor.opacity(dark ? 0.08 : 0.04) } }
            .accessibilityHidden(true)
    }
}

// Matched edges on both sides use the same deterministic fibre profile.
private struct TornEdge: Shape {
    var opened: CGFloat
    let stub: Bool
    var animatableData: CGFloat {
        get { opened }
        set { opened = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let outer = stub ? rect.minX : rect.maxX
        let seam = stub ? rect.maxX : rect.minX
        p.move(to: CGPoint(x: outer, y: 0))
        for i in 0...64 {
            let t = CGFloat(i) / 64
            let notch = max(0, 1 - min(t, 1-t) * rect.height / 3.5)
            let fibre = t < opened ? CGFloat((i * 37 + i * i * 11) % 23) / 12 - 0.9 : 0
            let cut = (stub ? -1.0 : 1.0) * notch * 3
            let lift = stub ? 0 : max(0, opened - t) * 11
            p.addLine(to: CGPoint(x: seam + cut + fibre + lift, y: t * rect.height))
        }
        p.addLine(to: CGPoint(x: outer, y: rect.height))
        p.closeSubpath()
        return p
    }
}

private struct Peel: AnimatableModifier {
    var progress: CGFloat
    let dark: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let p = min(1, max(0, progress))
        let rip = min(1, p / 0.73)
        let release = max(0, (p - 0.73) / 0.27)
        let bend = sin(.pi * p)
        return content
            .background(Sheet(stub: false))
            .overlay(alignment: .leading) {
                if p > 0 {
                    LinearGradient(colors: [.black.opacity(0.19), .white.opacity(dark ? 0.24 : 0.82), .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 6 + bend * 19)
                        .mask(alignment: .top) {
                            GeometryReader { g in
                                Path { f in
                                    f.move(to: .zero)
                                    f.addLine(to: CGPoint(x: g.size.width, y: 0))
                                    f.addLine(to: CGPoint(x: 0, y: rip * g.size.height))
                                    f.closeSubpath()
                                }
                            }
                        }.allowsHitTesting(false)
                }
            }
            .clipShape(TornEdge(opened: rip, stub: false))
            .rotation3DEffect(.degrees(-6 * bend), axis: (0,1,0), anchor: .leading, perspective: 0.16)
            .rotationEffect(.degrees(0.7 * rip + 1.8 * release), anchor: .bottomLeading)
            .offset(x: 26 * release * release, y: 8 * release)
            .opacity(1 - release * release)
    }
}

private struct StubFade: AnimatableModifier {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        content.opacity(min(1, (1 - progress) * 3))
    }
}

struct AgendaSlip<Stub: View, Detail: View>: View {
    var progress: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder let stub: () -> Stub
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        let panel = RoundedRectangle(cornerRadius: 8, style: .continuous)
        detail()
            .padding(.leading, 12).padding(.trailing, 10)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .modifier(Peel(progress: progress, dark: scheme == .dark))
            .padding(.leading, 40)
            .overlay(alignment: .leading) {
                stub().frame(width: 40).frame(maxHeight: .infinity)
                    .background(Sheet(stub: true))
                    .overlay(alignment: .trailing) {
                        Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: 0, y: 500)) }
                            .stroke(.primary.opacity(0.24), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            .frame(width: 1).allowsHitTesting(false)
                    }
                    .clipShape(TornEdge(opened: progress, stub: true))
                    .modifier(StubFade(progress: progress))
            }
            .clipShape(panel)
            .overlay(panel.strokeBorder(.primary.opacity(contrast == .increased ? 0.46 : 0.105), lineWidth: 0.65)
                .opacity(1 - progress).allowsHitTesting(false))
            .shadow(color: .black.opacity(scheme == .dark ? 0.13 : 0.055), radius: 1, y: 1)
    }
}

// Keep only the slips that are being torn, never a second snapshot of the list.
// The store can publish its saved result immediately, even for the final pending row.
struct PaperQueue {
    struct Entry {
        let item: AgendaItem
        var index: Int
        var tearing = false
    }
    private(set) var entries: [String: Entry] = [:]
    mutating func hold(_ item: AgendaItem, at index: Int) {
        entries[item.id] = Entry(item: item, index: index)
    }
    mutating func begin(_ id: String) { entries[id]?.tearing = true }
    mutating func finish(_ id: String, removing: Bool = false) {
        guard let entry = entries.removeValue(forKey: id), removing else { return }
        for (key, other) in entries where other.index > entry.index {
            entries[key]?.index -= 1
        }
    }
    func displaying(_ rows: [AgendaItem]) -> [AgendaItem] {
        guard !entries.isEmpty else { return rows }
        var result = rows.filter { entries[$0.id] == nil }
        for entry in entries.values.sorted(by: { $0.index < $1.index }) {
            result.insert(entry.item, at: min(entry.index, result.count))
        }
        return result
    }
}
