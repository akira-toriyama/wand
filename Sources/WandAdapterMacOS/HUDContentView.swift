// HUD content layer of the cast overlay: draws the assist cards,
// the origin badge, and the armed decoration on top of `TrailView`'s
// blur. Holds no state of its own — every rect / colour / string was
// computed by `TrailView.layoutHUD`; this view only paints it.

import AppKit
import CoreGraphics
import Effects   // drawLinePets (shared line-pet drawing; re-exports Palette)
import Palette
import WandCore

/// HUD overlay drawn on top of `TrailView.blurView`: optional tint
/// fill (for the firing card), the hair border, the text — and for
/// the badge, the scale-in transform, the 2pt accent border, and the
/// icon. Reads state from its `owner` (TrailView) instead of holding
/// its own copy; layout was already computed there in `layoutHUD`.
final class HUDContentView: NSView {
    weak var owner: TrailView?
    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let o = owner else { return }
        let now = CACurrentMediaTime()

        for c in o.cardLayouts {
            // Armed cue + line-pets run only on the firing card
            // mid-stroke; other cards always render at rest.
            // `holdingFinal` means the gesture already fired — past
            // the moment either cue makes sense.
            let live = c.kind == .fires && !o.holdingFinal
            let armed: ArmedEffect = live ? o.effectArmed : .off
            let pets: [LinePet] = live ? o.cardLinePets : []
            drawCard(c, in: o, pose: armed.pose(at: now), at: now,
                     armed: armed, linePets: pets)
        }

        // Exiting cards drawn on top so their final fade frame can't be
        // covered by a live card the next layout pass happens to put in
        // the same spot.
        for ex in o.exitingCards {
            let pose = ex.effect.pose(after: now - ex.startedAt,
                                      intensity: o.effectIntensity)
            drawCard(ex.layout, in: o, pose: pose, at: now,
                     armed: .off, linePets: [])
        }

        if let b = o.badgeLayout {
            let cx = b.rect.midX, cy = b.rect.midY
            NSGraphicsContext.saveGraphicsState()
            let tx = NSAffineTransform()
            tx.translateX(by: cx, yBy: cy)
            tx.scaleX(by: b.scale, yBy: b.scale)
            tx.translateX(by: -cx, yBy: -cy)
            tx.concat()
            let bgPath = NSBezierPath(roundedRect: b.rect,
                                      xRadius: 10, yRadius: 10)
            // Badge backdrop priority:
            //   1. Themed solid (palette.badgeBackgroundColor) —
            //      drawn even when blur is on, so it sits between
            //      the vibrancy and the icon (the theme colour
            //      wins over the frost).
            //   2. Else, when blur is off, fall back to a dark
            //      rounded fill so the icon still has contrast on
            //      the transparent overlay window.
            //   3. Default (blur on, no theme) — no fill; the
            //      blurView under the masked badge rect carries
            //      the historical frosted look.
            if let themed = o.badgeBackgroundColor {
                themed.withAlphaComponent(0.95).setFill()
                bgPath.fill()
            } else if !o.blurEnabled {
                NSColor.black.withAlphaComponent(0.8).setFill()
                bgPath.fill()
            }
            b.border.withAlphaComponent(0.95).setStroke()
            bgPath.lineWidth = 2
            bgPath.stroke()
            // Padding so the app's own squircle isn't flush with the
            // badge's rounded edge.
            let pad: CGFloat = 6
            b.icon.draw(in: b.rect.insetBy(dx: pad, dy: pad),
                        from: .zero, operation: .sourceOver,
                        fraction: 1.0,
                        respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Draw one card (fill + border + text) in `pose`, whose `alpha`
    /// multiplies into the CGContext so the entire card fades uniformly.
    /// `armed` layers a live "would-fire-on-release" cue on top; `linePets`
    /// walk the rect's outline, independent of `armed` so the two
    /// stack. Only the firing card mid-stroke passes a non-`.off`
    /// armed or a non-empty `linePets`.
    private func drawCard(_ c: TrailView.CardLayout,
                          in o: TrailView,
                          pose: CardPose, at now: TimeInterval,
                          armed: ArmedEffect, linePets: [LinePet]) {
        let cornerR: CGFloat = 10

        NSGraphicsContext.saveGraphicsState()
        if pose.alpha < 1 {
            NSGraphicsContext.current?.cgContext.setAlpha(pose.alpha)
        }
        if pose.dx != 0 || pose.dy != 0 || pose.scale != 1 {
            let cx = c.rect.midX, cy = c.rect.midY
            let tx = NSAffineTransform()
            tx.translateX(by: cx + pose.dx, yBy: cy + pose.dy)
            tx.scaleX(by: pose.scale, yBy: pose.scale)
            tx.translateX(by: -cx, yBy: -cy)
            tx.concat()
        }
        let bg = NSBezierPath(roundedRect: c.rect,
                              xRadius: cornerR, yRadius: cornerR)
        // Resolve cycle-driven colours once per card draw. Trail's
        // strobe period + stroke seed feed cards too, so trail and
        // borders cycle in lockstep (and splatoon picks the same
        // team colour each stroke).
        // Fill priority: firing card's accent > body-color knob >
        // transparent (historical). The firing accent stays loud so
        // the "fires on release" signal isn't lost when body-color
        // is set.
        let bodyFill = c.fill
            ?? o.cardBodyMode?.currentColor(at: now,
                                             strokeSeed: o.strokeSeed,
                                             cyclePeriod: o.colorCyclePeriod)
        if let fill = bodyFill {
            fill.setFill()
            bg.fill()
        }
        let border = o.cardBorderMode.currentColor(
            at: now, strokeSeed: o.strokeSeed,
            cyclePeriod: o.colorCyclePeriod)
        border.setStroke()
        bg.lineWidth = 1
        bg.stroke()
        c.text.draw(with: c.rect.insetBy(dx: AssistCards.padding.width,
                                          dy: AssistCards.padding.height),
                    options: TrailView.textOpts)
        // Decorations that paint *around* the card rather than
        // transforming it. Drawn after text so they overlay any glyph
        // bleed at the edge. The `border` colour above feeds these so
        // they always read as the card's own accent.
        drawArmedDecoration(armed, on: c.rect, cornerR: cornerR,
                            accent: border, now: now)
        // Line-pets walk the card's outline, independent of `armed`.
        // Theme-agnostic: each pet's silhouette is its own colour
        // signature (yellow `chomp` / red `ghost`), so the array
        // renders the same under any `[cast].theme`. Pets chase each
        // other in array order — first leads, the rest trail by a
        // fixed `petChaseGapPt` so the listing reads as a chase
        // rather than evenly spaced dots. Pet sizes scale with
        // `cardFontSize` so a larger card font gets proportionally
        // larger pets — without this, the ghost shrinks visually as
        // the card grows.
        if !linePets.isEmpty {
            let petScale = max(1.0, o.cardFontSize / 13.0)
            // Shared sill drawing. `insetBy(-1)` keeps the pet riding ON
            // the card border (just outside it); cast runs a calmer 110
            // pt/s than the tome rim; chaseGap omitted = sill's 24*scale
            // default (== wand's prior `24 * petScale`).
            drawLinePets(linePets, on: c.rect.insetBy(dx: -1, dy: -1),
                         now: now, scale: petScale, speed: 110)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Continuous "armed" decoration drawn around the firing card
    /// while a stroke is in progress. `pulse` and `shake` have none:
    /// they are the card's pose.
    private func drawArmedDecoration(_ armed: ArmedEffect,
                                      on rect: CGRect,
                                      cornerR: CGFloat,
                                      accent: NSColor,
                                      now: TimeInterval) {
        switch armed {
        case .off, .pulse, .shake:
            return
        case .glow:
            // Outer halo: a wider, softer stroke sitting outside the
            // rect, alpha pulsing on a ~0.7s cycle.
            let halo = NSBezierPath(roundedRect: rect.insetBy(dx: -4, dy: -4),
                                    xRadius: cornerR + 4,
                                    yRadius: cornerR + 4)
            halo.lineWidth = 6
            accent.withAlphaComponent(ArmedEffect.glowAlpha(at: now)).setStroke()
            halo.stroke()
        case .sparkle:
            for star in ArmedEffect.stars(around: rect, at: now) {
                let r: CGFloat = 1.6
                let dot = NSBezierPath(ovalIn:
                    CGRect(x: star.center.x - r, y: star.center.y - r,
                           width: 2 * r, height: 2 * r))
                accent.withAlphaComponent(star.alpha).setFill()
                dot.fill()
            }
        case .marching:
            // Dashed border whose dash phase advances over time —
            // "marching ants" reading. Drawn over the existing solid
            // border so the underlying colour bleeds through the gaps.
            let path = NSBezierPath(roundedRect: rect,
                                    xRadius: cornerR, yRadius: cornerR)
            path.setLineDash(ArmedEffect.marchingDash,
                             count: ArmedEffect.marchingDash.count,
                             phase: ArmedEffect.marchingPhase(at: now))
            path.lineWidth = 2
            accent.withAlphaComponent(0.95).setStroke()
            path.stroke()
        }
    }
}
