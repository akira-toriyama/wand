// The assist cards, the badge, and the cards that leave.

import AppKit
import Effects
import SwiftUI
import ThemeKitUI
import WandCore

/// The overlay of one display.
struct CastView: View {
    /// Nil shows nothing and runs no clock.
    let scene: CastScene?
    let display: CGRect

    var body: some View {
        if let scene {
            ZStack {
                CastTrailLayer(scene: scene, display: display)
                TimelineView(EffectClock(end: scene.cardsRestAt)) { timeline in
                    cards(of: scene, at: max(scene.sampledAt,
                                             timeline.date.timeIntervalSinceReferenceDate))
                }
            }
        }
    }

    @ViewBuilder
    private func cards(of scene: CastScene, at now: TimeInterval) -> some View {
        let look = scene.look
        ZStack {
            ForEach(scene.cards.filter { shows($0.rect) }, id: \.kind) { card in
                let armed = card.kind == .fires ? look.armed : .off
                CardView(card: card, look: look, now: now, armed: armed,
                         pets: card.kind == .fires ? look.pets : [])
                    .scaleEffect(armed.scale(at: now))
                    .offset(x: armed.shift(at: now))
                    // The blur does not move with the cue.
                    .background { if look.blurs { Frost(size: card.rect.size) } }
                    .position(place(card.rect))
            }
            // Over the cards that are up, so that none of those covers the end
            // of a fade.
            ForEach(scene.leaving.filter { shows($0.card.rect) }) { leaving in
                LeavingCardView(leaving: leaving, look: look, now: now)
                    .position(place(leaving.card.rect))
            }
            if let badge = scene.badge, shows(badge.rect) {
                BadgeView(badge: badge, look: look, now: now)
                    .position(place(badge.rect))
            }
        }
    }

    private func shows(_ rect: CGRect) -> Bool { display.intersects(rect) }

    private func place(_ rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX - display.minX, y: rect.midY - display.minY)
    }
}

/// The blur under a card or the badge. It has the size that it shows, and is
/// not scaled: the material is an AppKit view.
private struct Frost: View {
    let size: CGSize
    var scale: CGFloat = 1

    var body: some View {
        ThemedBackdropView(palette: CastLook.frost, in: RoundedRectangle(
            cornerRadius: corner * scale, style: .circular))
            .frame(width: size.width * scale, height: size.height * scale)
    }
}

/// Of a card and of the badge.
private let corner: CGFloat = 10
private let edge = RoundedRectangle(cornerRadius: corner, style: .circular)

/// One card at rest, without its blur.
private struct CardView: View {
    let card: CastScene.Card
    let look: CastLook
    let now: TimeInterval
    var armed = ArmedEffect.off
    var pets: [LinePet] = []

    var body: some View {
        let border = look.color(look.cardBorder, at: now, seed: card.seed)
        VStack(alignment: .leading, spacing: AssistCards.rowSpacing) {
            ForEach(card.content.rows.indices, id: \.self) { row(card.content.rows[$0]) }
        }
        .frame(width: card.rect.width - 2 * AssistCards.padding.width,
               height: card.rect.height - 2 * AssistCards.padding.height, alignment: .topLeading)
        .frame(width: card.rect.width, height: card.rect.height)
        .background {
            edge.fill(card.fill.map { Color(nsColor: $0) } ?? .clear)
                .stroke(Color(nsColor: border), lineWidth: 1)
        }
        .overlay { ArmedCue(armed: armed, color: border, now: now) }
        .overlay { if !pets.isEmpty { walk } }
    }

    private func row(_ row: CardContent.Row) -> some View {
        let fonts = card.content.fonts
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let width = row.columns.appIcon { icon(row.appIcon, width) }
            if let width = row.columns.arrows {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(row.nextArrow).font(Font(fonts.nextArrow))
                        .foregroundStyle(Color(nsColor: card.nextArrow))
                    Text(row.laterArrows).font(Font(fonts.laterArrows))
                        .foregroundStyle(Color(nsColor: card.icon))
                }
                .fixedSize()
                .frame(width: width, alignment: .leading)
            }
            if let width = row.columns.icon { icon(row.icon, width) }
            Text(row.name).font(Font(fonts.name))
                .foregroundStyle(Color(nsColor: card.text))
                // SwiftUI may measure a hair more than AppKit did.
                .frame(width: ceil(row.nameWidth) + 1, alignment: .leading)
                .fixedSize()
        }
        .frame(height: row.height)
    }

    /// Centered on the middle of the capitals.
    private func icon(_ image: NSImage?, _ width: CGFloat) -> some View {
        let capHeight = card.content.fonts.name.capHeight
        return Image(nsImage: image ?? NSImage())
            .renderingMode(image?.isTemplate == true ? .template : .original)
            .resizable()
            .foregroundStyle(Color(nsColor: card.icon))
            .frame(width: card.content.iconSize, height: card.content.iconSize)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHeight / 2 }
            .frame(width: width, alignment: .leading)
            .accessibilityHidden(true)
    }

    /// The pets walk 1 pt outside the edge. They are larger on a larger font.
    private var walk: some View {
        let scale = max(1, look.cardFontSize / 13), margin = 20 * scale
        var pets = LinePetsView(pets: pets, inset: margin - 1, scale: scale, speed: 110)
        // At 30 frames a second a step is 4 pt.
        pets.maxFramesPerSecond = 60
        return pets.padding(-margin).accessibilityHidden(true)
    }
}

/// What an armed cue draws around the firing card. `pulse` and `shake` move the
/// card instead.
private struct ArmedCue: View {
    let armed: ArmedEffect
    let color: NSColor
    let now: TimeInterval

    var body: some View {
        switch armed {
        case .off, .pulse, .shake:
            EmptyView()
        case .glow:
            RoundedRectangle(cornerRadius: corner + 4, style: .circular)
                .stroke(shade(ArmedEffect.glowAlpha(at: now)), lineWidth: 6)
                .padding(-4)
        case .sparkle:
            // A star is at most 9 pt from the edge.
            let margin: CGFloat = 12, radius: CGFloat = 1.6
            Canvas { context, size in
                let card = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin)
                for star in ArmedEffect.stars(around: card, at: now) {
                    context.fill(Path(ellipseIn: CGRect(origin: star.center, size: .zero)
                        .insetBy(dx: -radius, dy: -radius)), with: .color(shade(star.alpha)))
                }
            }
            .padding(-margin)
            .accessibilityHidden(true)
        case .marching:
            // SwiftUI runs along the edge clockwise. A growing phase would move
            // the dashes against that.
            edge.stroke(shade(0.95), style: StrokeStyle(
                lineWidth: 2, dash: ArmedEffect.marchingDash,
                dashPhase: -ArmedEffect.marchingPhase(at: now)))
        }
    }

    private func shade(_ alpha: CGFloat) -> Color { Color(nsColor: color.withAlphaComponent(alpha)) }
}

/// A card on its way out, with the dots that it bursts into.
private struct LeavingCardView: View {
    let leaving: CastScene.LeavingCard
    let look: CastLook
    let now: TimeInterval

    var body: some View {
        let frame = look.exit(leaving.effect, after: now - leaving.start)
        CardView(card: leaving.card, look: look, now: now)
            .scaleEffect(frame.scale)
            .background {
                if look.blurs { Frost(size: leaving.card.rect.size, scale: frame.scale) }
            }
            .opacity(frame.alpha)
            .offset(x: frame.dx, y: frame.dy)
            .overlay { if let dots = look.exitDots(leaving.effect) { burst(dots) } }
    }

    private func burst(_ emission: ParticleEmission) -> some View {
        // Past the longest flight of a dot.
        let reach = 260 * look.intensity.multiplier + 10
        let effect = leaving.effect, count = emission.count
        var one = emission
        one.count = 1
        return ParticleBurstView(
            emission: one, colors: CastLook.dotColors, seed: leaving.dotSeed,
            // The speeds and the count of `emission` have the intensity already.
            intensity: .normal, duration: effect.duration,
            radiusSpeed: CastLook.dotRadiusSpeed,
            emitters: { bounds in
                let card = bounds.insetBy(dx: reach, dy: reach)
                let y = effect == .fireworks ? card.maxY - 4 : card.minY + 4
                // The golden ratio spreads the dots evenly along the edge.
                return (0..<count).map { i in
                    let along = (Double(i) * 0.618033988749895).truncatingRemainder(dividingBy: 1)
                    return CGPoint(x: card.minX + along * card.width, y: y)
                }
            })
            .padding(-reach)
            .accessibilityHidden(true)
    }
}

/// The icon of the app that the stroke acts on, at the start of the stroke.
private struct BadgeView: View {
    let badge: CastScene.Badge
    let look: CastLook
    let now: TimeInterval

    var body: some View {
        let scale = look.badgePops ? CastBadge.scale(after: now - badge.start) : 1
        Image(nsImage: badge.icon)
            .resizable()
            .interpolation(.high)
            // So that the icon's own squircle does not touch the edge.
            .padding(6)
            .frame(width: badge.rect.width, height: badge.rect.height)
            .background {
                edge.fill(body(over: look.blurs))
                    .stroke(Color(nsColor: badge.border.withAlphaComponent(0.95)), lineWidth: 2)
            }
            .scaleEffect(scale)
            .background { if look.blurs { Frost(size: badge.rect.size, scale: scale) } }
            .accessibilityHidden(true)
    }

    private func body(over blur: Bool) -> Color {
        if let body = look.badgeBody { return Color(nsColor: body.withAlphaComponent(0.95)) }
        return blur ? .clear : .black.opacity(0.8)
    }
}
