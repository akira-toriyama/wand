import AppKit
import PaletteKit   // NSColor.parseToken

/// Dynamic colour mode for the cast trail. Resolved from
/// `[cast.overlay.trail].color` / `.color-no-match` strings — empty
/// or hex / named falls into `.static`; reserved tokens map to
/// time-based animation modes (`rainbow`, `neon`) or to a per-stroke
/// random pick (`splatoon`).
///
/// The mode is consumed per-frame in `TrailView.draw(_:)` via
/// `currentColor(at:strokeSeed:)` — time-cycling modes change colour
/// as the cursor moves (each sample is a redraw); `splatoon` reads
/// the per-stroke seed so one stroke stays in one team's colour
/// even though the seed is fresh per stroke.
@MainActor
public enum TrailColorMode: Equatable {
    case `static`(NSColor)
    /// Smooth hue cycle; the period is the caller's `cyclePeriod`.
    case rainbow
    /// Smooth interpolation through `Inks.neon`; same
    /// `cyclePeriod` contract as `rainbow`.
    case neon
    /// Random pick from `Inks.splatoon`, deterministic
    /// per stroke (so the trail stays one team's colour through the
    /// whole drag rather than strobing).
    case splatoon

    /// Parse a trail-colour config string into a mode. `fallback` is
    /// used when the string is empty or doesn't parse as a colour or
    /// reserved token.
    public static func parse(_ s: String, fallback: NSColor) -> TrailColorMode {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        switch t {
        case "rainbow":  return .rainbow
        case "neon":     return .neon
        case "splatoon": return .splatoon
        default:
            return .static(NSColor.parseToken(s) ?? fallback)
        }
    }

    /// The colour changes while a stroke is being drawn.
    var cycles: Bool { self == .rainbow || self == .neon }

    /// Resolve the mode to a concrete colour at the given time.
    /// `cyclePeriod` (in seconds) controls how fast the dynamic
    /// modes (`rainbow` / `neon`) cycle — smaller = faster strobe,
    /// larger = slower drift. `splatoon` is determined entirely by
    /// `strokeSeed` (time and period have no effect — one team's
    /// ink for the whole stroke). Static modes ignore both.
    public func currentColor(at time: TimeInterval,
                              strokeSeed: UInt64,
                              cyclePeriod: TimeInterval) -> NSColor {
        switch self {
        case .static(let c):
            return c
        case .rainbow:
            let h = (time / cyclePeriod)
                .truncatingRemainder(dividingBy: 1.0)
            return NSColor(hue: CGFloat(h), saturation: 0.90,
                           brightness: 1.0, alpha: 1.0)
        case .neon:
            return Self.cycle(Inks.neon,
                              at: time, period: cyclePeriod)
        case .splatoon:
            let pal = Inks.splatoon
            return pal.isEmpty
                ? .systemBlue
                : pal[Int(strokeSeed % UInt64(pal.count))]
        }
    }

    /// Smoothly interpolate through a palette over `period` seconds.
    /// Linear `blended(withFraction:of:)` between adjacent palette
    /// entries — good enough for vivid neon hues (perceptual lerp
    /// would only matter near grey).
    private static func cycle(_ palette: [NSColor],
                               at time: TimeInterval,
                               period: TimeInterval) -> NSColor {
        let n = palette.count
        guard n > 0 else { return .systemBlue }
        let p = (time / period).truncatingRemainder(dividingBy: 1.0)
        let idxF = p * Double(n)
        let i0 = Int(floor(idxF)) % n
        let i1 = (i0 + 1) % n
        let f = CGFloat(idxF - Double(i0))
        return palette[i0].blended(withFraction: f, of: palette[i1])
            ?? palette[i0]
    }
}
