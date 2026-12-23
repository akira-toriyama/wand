// What a fired cast leaves at the cursor: the fire burst and the fire decal.
// Each is a sill view in a click-through window of its own, so that casts fired
// in quick succession overlap. They do not depend on `[cast.overlay].enabled`.
//
// Points are in AppKit screen coordinates (Y up).

import AppKit
import Effects
import Palette
import SwiftUI
import ThemeKitUI

@MainActor
public enum FireEffects {

    // MARK: - Fire burst

    /// Flat dots in five hues around `color`, flying out from `point`.
    public static func burst(at point: CGPoint, color: NSColor,
                             intensity: EffectIntensity) {
        show(burstView(color, intensity), around: point,
             side: burstSide(intensity), for: burstDuration)
    }

    private static func burstView(_ color: NSColor,
                                  _ intensity: EffectIntensity) -> some View {
        ParticleBurstView(emission: burstEmission(intensity),
                          // A one-shot burst always rolls the same dots; the
                          // order of the colors is what differs.
                          colors: burstColors(color).shuffled(),
                          intensity: intensity,
                          duration: burstDuration,
                          radiusSpeed: burstRadiusSpeed)
            .opacity(color.alphaComponent)
    }

    static let burstDuration: TimeInterval = 0.78
    static let burstRadiusSpeed = -3.6

    /// The numbers reproduce the Core Animation emitter of wand 13, measured
    /// from its pixels on a 2x display. That emitter was already running when its
    /// window appeared, hence the negative `birth` times: the first frame
    /// shows a full disc of dots.
    static func burstEmission(_ intensity: EffectIntensity) -> ParticleEmission {
        ParticleEmission(
            count: 351,
            launch: .sphere(speed: 185...255),
            // `intensity` scales the count and the speed, not the gravity.
            gravity: 80 * intensity.multiplier,
            radius: 4.8...7.2,
            life: (0.5 / burstDuration)...(0.7 / burstDuration),
            birth: -0.7...0.08,
            alphaSpeed: -1.5,
            shape: .dot)
    }

    /// Side of the square that holds every dot: the longest flight, the fall
    /// and the radius of a dot, on both sides of the center.
    static func burstSide(_ intensity: EffectIntensity) -> CGFloat {
        let k = intensity.multiplier, life = 0.7
        return 2 * (255 * k * life + 80 * k * life * life / 2 + 7.2)
    }

    /// `color` and its neighbors at ±15° and ±30° of hue. A gray has no hue
    /// to turn, so its burst is all one color.
    static func burstColors(_ color: NSColor) -> [UInt32] {
        guard let srgb = color.usingColorSpace(.sRGB) else { return [] }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
        srgb.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        return [0, -30, 30, -15, 15].compactMap { degrees in
            let hue = h + degrees / 360
            return HexColor(NSColor(hue: hue - floor(hue), saturation: s,
                                    brightness: b, alpha: 1))?.rgb
        }
    }

    // MARK: - Fire decal

    /// An ink splatter about `size` points wide that stays for two thirds of
    /// `duration`, then fades. Every call rolls a new shape and new inks.
    public static func decal(at point: CGPoint, size: CGFloat,
                             duration: TimeInterval) {
        show(decalView(size, duration), around: point, side: decalSide(size),
             for: duration)
    }

    private static func decalView(_ size: CGFloat, _ duration: TimeInterval) -> some View {
        InkSplatterView(colors: Inks.splatoon.compactMap { HexColor($0)?.rgb },
                        seed: .random(in: .min ... .max),
                        duration: duration,
                        size: { _ in Double(size) })
    }

    /// Side of the square that holds the splatter: its longest spikes reach
    /// past `size`.
    static func decalSide(_ size: CGFloat) -> CGFloat { size * 1.25 }

    // MARK: - Window

    private static var isWarm = false

    /// Draws both effects once in a window that nobody sees. The first drawing
    /// of a process loads SwiftUI and compiles Metal shaders. In a fresh VM
    /// that can take longer than a burst lives, and then the first burst never
    /// shows.
    public static func warmUp() {
        guard !isWarm else { return }
        isWarm = true
        show(ZStack { burstView(.white, .normal); decalView(60, burstDuration) },
             around: .zero, side: burstSide(.normal), for: burstDuration, alpha: 0)
    }

    private static func show(_ effect: some View, around point: CGPoint,
                             side: CGFloat, for seconds: TimeInterval,
                             alpha: CGFloat = 1) {
        let shell = OverlayShell(level: .screenSaver, rootView: effect)
        shell.panel.alphaValue = alpha
        shell.show(at: CGRect(x: point.x - side / 2, y: point.y - side / 2,
                              width: side, height: side).integral)
        Task {
            // The effect's clock starts at its first frame, which comes a
            // little after the window.
            try? await Task.sleep(for: .seconds(seconds + 0.2))
            shell.hide()
        }
    }
}
