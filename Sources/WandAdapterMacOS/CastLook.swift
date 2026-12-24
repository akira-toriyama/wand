// `[cast.overlay]`, `[cast].theme` and `[cast].intensity`, as the colors and
// the numbers that the overlay draws with.

import AppKit
import Effects
import Motion
import Palette
import PaletteKit
import WandCore

@MainActor
struct CastLook {
    /// The overlay is dark whatever the system's setting is, as the tome is.
    static let appearance = NSAppearance(named: .darkAqua)!

    let blurs: Bool

    let match, noMatch: TrailColorMode
    let outline: TrailColorMode?
    let trailWidth: CGFloat
    let trailStyle: TrailStyle
    let straightens: Bool
    let holdDuration: TimeInterval
    let banner: NoMatchBanner

    let cardBorder, cardText: TrailColorMode
    /// Nil shows the bare blur.
    let cardBody: TrailColorMode?
    let cardFontSize: CGFloat
    let fire, cancel: ExitEffect
    let armed: ArmedEffect
    let pets: [LinePet]
    let showsAppIcon: Bool
    let intensity: EffectIntensity

    let badgeEnabled, badgePops: Bool
    let badgeSize: CGFloat
    /// Nil shows the bare blur.
    let badgeBody: NSColor?

    /// The recognizer's threshold, so that the trail's corners are where the
    /// recognizer splits the stroke.
    let minStrokePx: CGFloat
    private let cyclePeriod: TimeInterval

    init(_ cfg: WandConfig) {
        let overlay = cfg.overlay, trail = overlay.trail, cards = overlay.cards
        let theme = wandCastPalette(cfg.theme)
        blurs = overlay.blurEnabled
        cyclePeriod = TimeInterval(overlay.colorCycleMs) / 1000

        match = .parse(trail.color, fallback: .systemBlue)
        noMatch = .parse(trail.colorNoMatch, fallback: .systemRed)
        outline = trail.colorOutline.isEmpty
            ? nil : .parse(trail.colorOutline, fallback: .black)
        trailWidth = CGFloat(trail.width)
        trailStyle = trail.style
        straightens = trail.straightenOnTurn
        holdDuration = TimeInterval(trail.finalHoldMs) / 1000
        banner = overlay.noMatch.kind

        // The cards' colors come from the theme alone. An empty one stands for
        // the native look.
        cardBorder = .parse(theme.cardsBorderColor,
                            fallback: .white.withAlphaComponent(0.18))
        cardBody = theme.cardsBodyColor.isEmpty
            ? nil : .parse(theme.cardsBodyColor, fallback: .clear)
        cardText = .parse(theme.cardsTextColor, fallback: .white)
        cardFontSize = CGFloat(cards.fontSize)
        fire = cards.fire
        cancel = cards.cancel
        armed = cards.armed
        pets = cards.linePets
        showsAppIcon = cards.firesAppIcon
        intensity = cfg.intensity

        badgeEnabled = overlay.badge.enabled
        badgePops = overlay.badge.animEnabled
        badgeSize = CGFloat(overlay.badge.size)
        badgeBody = theme.badgeBackgroundColor.isEmpty
            ? nil : NSColor.parseToken(theme.badgeBackgroundColor)
        minStrokePx = CGFloat(cfg.recognition.minStrokePx)
    }

    // MARK: - Colors

    /// `mode` at `time`, in the dark appearance. `seed` is the stroke's: it
    /// picks the ink of `splatoon`.
    func color(_ mode: TrailColorMode, at time: TimeInterval, seed: UInt64) -> NSColor {
        Self.dark(mode.currentColor(at: time, strokeSeed: seed, cyclePeriod: cyclePeriod))
    }

    static func dark(_ color: NSColor) -> NSColor {
        var resolved = color
        appearance.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        return resolved
    }

    /// The fill of a card, nil for the bare blur. The firing card has the match
    /// color; it is more opaque without the blur, where nothing dark is under it.
    func cardFill(_ kind: CardKind, accent: NSColor, at time: TimeInterval,
                  seed: UInt64) -> NSColor? {
        if kind == .fires { return accent.withAlphaComponent(blurs ? 0.5 : 0.78) }
        return blurs ? cardBody.map { color($0, at: time, seed: seed) }
                     : .black.withAlphaComponent(0.8)
    }

    /// What is written on a card: the names, and the icons together with the
    /// arrows after the first.
    func cardInks(_ kind: CardKind, on fill: NSColor?, firing mode: TrailColorMode,
                  at time: TimeInterval, seed: UInt64) -> (text: NSColor, icon: NSColor) {
        let text = color(cardText, at: time, seed: seed), icon = Self.dark(.labelColor)
        let ground = fill ?? .clear
        guard kind == .fires else {
            return (readable(text, on: ground) ?? text, readable(icon, on: ground) ?? icon)
        }
        // The rule icon changes only together with the text. A match color that
        // cycles would flip both between black and white in the middle of a
        // stroke, so it keeps the theme's.
        let replacement = mode.cycles ? nil : readable(text, on: ground)
        return (replacement ?? text, replacement ?? icon)
    }

    /// Black or white to use on `fill` when `color` cannot be read there; nil
    /// when it can.
    private func readable(_ color: NSColor, on fill: NSColor) -> NSColor? {
        guard let color = HexColor(color), let fill = HexColor(fill) else { return nil }
        return CardContrast.replacement(
            for: color, onFill: fill,
            over: blurs ? CardContrast.blurOverBlack : HexColor(0x000000))
            .map { NSColor(hex: $0.rgb, $0.alpha) }
    }

    /// The material of the system's menus, bare: the views draw the fill.
    static let frost = pal.with(
        background: .some(nil), backgroundAlpha: .some(nil),
        vibrancyMaterial: .some(.menu))

    // MARK: - Exits

    /// A leaving card, `elapsed` seconds after it began to leave.
    func exit(_ effect: ExitEffect, after elapsed: TimeInterval) -> TransitionFrame {
        resolveExit(effect, progress: elapsed / effect.duration, tuning: Self.exits,
                    intensity: intensity)
    }

    private static let exits: ExitTuning = {
        let linear = ThemedTransition.Easing { $0 }
        func move(_ amount: Double, _ easing: ThemedTransition.Easing = linear) -> ExitTuning.Move {
            .init(amount, easing: easing, fade: linear)
        }
        return ExitTuning(
            fade: linear, explode: move(0.6), drop: move(240, .init { $0 * $0 }),
            rise: move(120), slide: move(260),
            vibrate: Jitter(x: .init(amplitude: 10, frequency: 4), endAlpha: 0),
            // Gone at half time, so that the particles take over.
            burst: .init { 2 * $0 })
    }()

    /// The dots of a card that leaves with `fireworks` or `confetti`; nil for
    /// the other effects.
    ///
    /// The numbers reproduce the Core Animation emitter of wand 13, measured from
    /// its pixels: `fireworks` left the bottom edge to the right and fell;
    /// `confetti` left the top edge to the left and floated up. That emitter threw
    /// its dots in a cone around the axis, denser near it. The box of `launch` has
    /// the mean and the spread of those velocities. The emitter was already running
    /// when it appeared, hence the negative birth.
    func exitDots(_ effect: ExitEffect) -> ParticleEmission? {
        let k = intensity.multiplier, duration = effect.duration
        switch effect {
        case .fireworks:
            let birth = -0.8...0.12
            return ParticleEmission(
                count: Int(480 * k * (birth.upperBound - birth.lowerBound)),
                launch: .cone(vx: 64 * k ... 196 * k, vy: -148 * k ... 148 * k),
                gravity: 160 * k, radius: 2.4...3.6,
                life: 0.6 / duration...0.8 / duration, birth: birth,
                alphaSpeed: -1.2, shape: .dot)
        case .confetti:
            // The dots have faded out at 0.83 s, before their life ends.
            let birth = -0.84...0.12
            return ParticleEmission(
                count: Int(180 * k * (birth.upperBound - birth.lowerBound)),
                launch: .cone(vx: -118 * k ... -58 * k, vy: -22 * k ... 22 * k),
                gravity: -90 * k, radius: 2.4...3.6,
                life: 1...1, birth: birth,
                alphaSpeed: -1.2, shape: .dot)
        default:
            return nil
        }
    }

    static let dotRadiusSpeed = -1.2

    static let dotColors: [UInt32] = [
        NSColor.systemBlue, .systemGreen, .systemYellow, .systemOrange, .systemPink, .systemPurple,
    ].compactMap { HexColor(dark($0))?.rgb }
}
