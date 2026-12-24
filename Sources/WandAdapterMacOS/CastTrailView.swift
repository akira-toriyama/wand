// The trail in each `[cast.overlay.trail].style`, and the no-match banner.
// WandCore's `CastTrail` says where the line and each style's marks go, and
// sill's `Effects` rounds the corners and spaces the marks.

import AppKit
import Effects
import SwiftUI
import WandCore

/// The trail and the banner on one display.
struct CastTrailLayer: View {
    let scene: CastScene
    let display: CGRect

    var body: some View {
        TimelineView(EffectClock(end: scene.trailRestsAt)) { timeline in
            // Between samples both stand still, except for the banner's pop and
            // the hold.
            let now = max(scene.sampledAt, min(timeline.date.timeIntervalSinceReferenceDate,
                                               scene.trailRestsAt))
            ZStack {
                Canvas { context, _ in
                    context.translateBy(x: -display.minX, y: -display.minY)
                    TrailPainter(scene, at: now).paint(in: &context)
                }
                .accessibilityHidden(true)
                if scene.look.banner == .gameOver, let missedAt = scene.missedAt,
                   let cursor = scene.trail.cursor, scene.cursorDisplay == display {
                    GameOverView(elapsed: now - missedAt, cursor: cursor, display: display,
                                 glow: bannerGlow(at: now))
                }
            }
            .opacity(scene.trailAlpha(at: now))
        }
    }

    /// The banner glows as the line does, in the styles that draw one.
    private func bannerGlow(at now: TimeInterval) -> Color {
        let look = scene.look
        guard [.normal, .dashed, .dotted].contains(look.trailStyle) else { return .clear }
        return LineGlow.color(look.color(look.noMatch, at: now, seed: scene.seed))
    }
}

/// The glow of a trail that is a line.
private enum LineGlow {
    static let radius: CGFloat = 3.5
    static func color(_ line: NSColor) -> Color { Color(nsColor: line.withAlphaComponent(0.5)) }
}

/// One date per frame until `end`, then none: an overlay at rest has no clock.
struct EffectClock: TimelineSchedule, Equatable {
    static let interval = 1.0 / 60
    /// Seconds since the reference date.
    let end: TimeInterval

    func entries(from start: Date, mode: TimelineScheduleMode) -> some Sequence<Date> {
        let end = Date(timeIntervalSinceReferenceDate: end)
        // The last entry is `end` itself, where everything is in place.
        return sequence(first: start) { date in
            date < end ? min(date + Self.interval, end) : nil
        }
    }
}

@MainActor
private struct TrailPainter {
    private let trail: CastTrail
    private let look: CastLook
    private let isMatching: Bool
    private let seed: UInt64
    private let now: TimeInterval
    private let color: NSColor
    private let outline: NSColor?

    init(_ scene: CastScene, at now: TimeInterval) {
        (trail, look, isMatching) = (scene.trail, scene.look, scene.isMatching)
        (seed, self.now) = (scene.seed, now)
        color = look.color(isMatching ? look.match : look.noMatch, at: now, seed: seed)
        outline = look.outline.map { [look, seed] in look.color($0, at: now, seed: seed) }
    }

    func paint(in context: inout GraphicsContext) {
        guard trail.isVisible else { return }
        switch look.trailStyle {
        case .normal, .dashed, .dotted: line(in: &context)
        case .pixel, .rainbowRoad:      cells(in: &context)
        case .ascii:                    glyphs(in: &context)
        case .arrow:                    chevrons(in: &context)
        case .paws:                     paws(in: &context)
        }
    }

    /// A color at `alpha`, whatever alpha it has of its own.
    private func shade(_ color: NSColor, _ alpha: CGFloat) -> GraphicsContext.Shading {
        .color(Color(nsColor: color.withAlphaComponent(alpha)))
    }

    /// A mark every `spacing` pt along the trail, and one at each end.
    private func marks(every spacing: CGFloat) -> [PathMark] {
        resampleAlongPolyline(trail.points(straightened: look.straightens), interval: spacing)
            .map { PathMark(point: CGPoint(x: $0.point.x, y: $0.point.y),
                            tangent: CGVector(dx: $0.tangent.x, dy: $0.tangent.y)) }
    }

    /// The outline is the same line, 1 pt wider on each side.
    private func line(in context: inout GraphicsContext) {
        let width = look.trailWidth, dash = LineTrail.dash(look.trailStyle, width: width)
        let line = trail.line(straightened: look.straightens)
        func stroke(_ lineWidth: CGFloat, _ shading: GraphicsContext.Shading,
                    in context: GraphicsContext) {
            var path = Path()
            for step in roundedCornerPath(line.turns, radius: LineTrail.cornerRadius(lineWidth: lineWidth)) {
                switch step {
                case let .move(x, y): path.move(to: CGPoint(x: x, y: y))
                case let .line(x, y): path.addLine(to: CGPoint(x: x, y: y))
                case let .quadCurve(x, y, cx, cy):
                    path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
                }
            }
            for point in line.tail { path.addLine(to: point) }
            context.stroke(path, with: shading, style: StrokeStyle(
                lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dash))
        }
        if let outline { stroke(width + 2, shade(outline, 0.9), in: context) }
        context.drawLayer { glowing in
            glowing.addFilter(.shadow(color: LineGlow.color(color), radius: LineGlow.radius))
            stroke(width, shade(color, 0.9), in: glowing)
        }
    }

    /// In the order of the spectrum.
    private static let rainbowRoad: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen,
        .systemBlue, .systemIndigo, .systemPurple,
    ].map { CastLook.dark($0) }

    /// The rainbow road has its own colors only while the shape reaches a rule:
    /// the no-match color still has to show.
    private func cells(in context: inout GraphicsContext) {
        let colors = look.trailStyle == .rainbowRoad && isMatching ? Self.rainbowRoad : [color]
        let fills = colors.map { shade($0, 0.95) }
        let outline = outline.map { shade($0, 0.95) }
        let cells = PixelTrail.cells(along: marks(every: PixelTrail.spacing), width: look.trailWidth)
        for (i, cell) in cells.enumerated() {
            if let outline { context.fill(Path(cell), with: outline) }
            context.fill(Path(outline == nil ? cell : cell.insetBy(dx: 1, dy: 1)),
                         with: fills[PixelTrail.color(ofCell: i, of: fills.count)])
        }
    }

    /// Here the outline is a block behind each character: black under a green
    /// trail looks like the rain of The Matrix.
    private func glyphs(in context: inout GraphicsContext) {
        let font = NSFont.monospacedSystemFont(ofSize: AsciiTrail.fontSize, weight: .bold)
        let ink = Color(nsColor: color.withAlphaComponent(0.95))
        let glyphs = AsciiTrail.glyphs.map {
            context.resolve(Text($0).font(Font(font)).foregroundStyle(ink))
        }
        let slots = AsciiTrail.slots(
            along: marks(every: AsciiTrail.spacing), width: look.trailWidth,
            glyphSize: ("*" as NSString).size(withAttributes: [.font: font]), seed: seed, at: now)
        for slot in slots {
            if let outline { context.fill(Path(slot.rect), with: shade(outline, 0.95)) }
            context.draw(glyphs[slot.glyph], at: CGPoint(x: slot.rect.midX, y: slot.rect.midY))
        }
    }

    private func chevrons(in context: inout GraphicsContext) {
        let arrow = ArrowTrail(width: look.trailWidth)
        for mark in marks(every: arrow.spacing) {
            let path = Path { $0.addLines(arrow.chevron(at: mark)) }
            func stroke(_ color: NSColor, _ width: CGFloat) {
                context.stroke(path, with: shade(color, 0.95), style: StrokeStyle(
                    lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            if let outline { stroke(outline, arrow.lineWidth + 2) }
            stroke(color, arrow.lineWidth)
        }
    }

    /// The outline is a slightly larger print behind each one.
    private func paws(in context: inout GraphicsContext) {
        let paws = PawTrail(width: look.trailWidth)
        func print(_ color: NSColor) -> NSImage? {
            let configuration = NSImage.SymbolConfiguration(
                pointSize: paws.pointSize, weight: .semibold, scale: .medium)
                .applying(.init(hierarchicalColor: color))
            return NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        }
        guard let symbol = print(color) else { return }
        let size = symbol.size
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2,
                          width: size.width, height: size.height)
        let inked = context.resolve(Image(nsImage: symbol))
        let halo = outline.flatMap(print).map { context.resolve(Image(nsImage: $0)) }
        for place in paws.prints(along: marks(every: paws.spacing)) {
            var context = context
            context.translateBy(x: place.center.x, y: place.center.y)
            context.rotate(by: .radians(place.angle))
            if let halo {
                context.draw(halo, in: rect.insetBy(dx: -paws.outlinePad, dy: -paws.outlinePad))
            }
            context.draw(inked, in: rect)
        }
    }
}

/// The arcade's GAME OVER, where the firing card would be.
private struct GameOverView: View {
    let elapsed: TimeInterval
    let cursor: CGPoint
    let display: CGRect
    let glow: Color

    private static let red = Color(.sRGB, red: 1, green: 0.10, blue: 0.10)
    private static let yellow = Color(.sRGB, red: 1, green: 0.92, blue: 0)
    private static let text = "GAME OVER"
    private static let font = NSFont.monospacedSystemFont(ofSize: 22, weight: .bold)
    private static let size = (text as NSString).size(withAttributes: [.font: font])

    /// The letters as a path, since SwiftUI's `Text` has no outline.
    private static let letters: Path = {
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: font]))
        var path = Path()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var points = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &points)
            for (glyph, point) in zip(glyphs, points) {
                // Glyphs are Y up from the baseline.
                let place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                              tx: point.x, ty: font.ascender)
                if let outline = CTFontCreatePathForGlyph(font, glyph, nil) {
                    path.addPath(Path(outline), transform: place)
                }
            }
        }
        return path
    }()

    var body: some View {
        let rect = GameOverBanner.rect(around: Self.size, at: cursor, in: display)
        let card = RoundedRectangle(cornerRadius: 6, style: .circular)
        ZStack {
            card.fill(.black.opacity(0.92)).shadow(color: glow, radius: LineGlow.radius)
            card.stroke(Self.yellow, lineWidth: 2).shadow(color: glow, radius: LineGlow.radius)
            ZStack {
                Self.letters.fill(Self.red)
                Self.letters.stroke(Self.yellow, lineWidth: 0.03 * Self.font.pointSize)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .shadow(color: glow, radius: LineGlow.radius)
        }
        .frame(width: rect.width, height: rect.height)
        .scaleEffect(GameOverBanner.scale(after: elapsed))
        .opacity(GameOverBanner.alpha(after: elapsed))
        .accessibilityElement()
        .accessibilityLabel(Self.text)
        .position(x: rect.midX - display.minX, y: rect.midY - display.minY)
    }
}

// Throwaway canary: a source change that touches no macro.

extension EnvironmentValues {
    @Entry var throwawayCanary: Int = 0
}
