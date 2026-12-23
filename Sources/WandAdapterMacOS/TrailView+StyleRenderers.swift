// Trail style renderers for `TrailView` — the `[cast.overlay.trail].style`
// presets (`normal` / `dashed` / `dotted` / `pixel` / `ascii` /
// `rainbow-road` / `arrow` / `paws`). WandCore's `CastTrail` says where the
// line and each style's marks go, and sill's `Effects` rounds the corners
// and spaces the marks; this file paints them. Except for the rainbow road,
// colour never originates here — every renderer takes the already-resolved
// match / outline colours from `TrailView.draw`.

import AppKit
import CoreGraphics
import Effects   // resampleAlongPolyline, roundedCornerPath, nsBezierPath
import WandCore

extension TrailView {
    /// `normal` / `dashed` / `dotted` — they differ only in the dash
    /// pattern. When `outline` is set, the same path is stroked first with
    /// a wider line in the outline colour so the main stroke reads against
    /// backgrounds that would otherwise swallow it.
    func drawLine(color: NSColor, outline: NSColor?) {
        let dash = LineTrail.dash(trailStyle, width: strokeWidth)
        let line = trail.line(straightened: straightenOnTurn)
        func path(lineWidth: CGFloat) -> NSBezierPath {
            let radius = LineTrail.cornerRadius(lineWidth: lineWidth)
            let path = nsBezierPath(roundedCornerPath(line.turns, radius: radius),
                                    lineWidth: lineWidth)
            for p in line.tail { path.line(to: p) }
            if !dash.isEmpty {
                path.setLineDash(dash, count: dash.count, phase: 0)
            }
            return path
        }
        if let outline {
            // 2pt total extra (1pt each side) — visible without
            // dominating the trail.
            outline.withAlphaComponent(0.9).setStroke()
            path(lineWidth: strokeWidth + 2).stroke()
        }
        let glow = NSShadow()
        glow.shadowColor = color.withAlphaComponent(0.5)
        glow.shadowBlurRadius = 7
        glow.set()
        color.withAlphaComponent(0.9).setStroke()
        path(lineWidth: strokeWidth).stroke()
    }

    /// A mark every `spacing` pt along the trail, and one at each end.
    private func marks(every spacing: CGFloat) -> [PathMark] {
        resampleAlongPolyline(trail.points(straightened: straightenOnTurn),
                              interval: spacing)
            .map { PathMark(point: CGPoint(x: $0.point.x, y: $0.point.y),
                            tangent: CGVector(dx: $0.tangent.x, dy: $0.tangent.y)) }
    }

    /// Rainbow-road palette — spectrum-ordered (ROYGBIV) so the
    /// trail reads as a rainbow track.
    private static let rainbowRoadColors: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen,
        .systemBlue, .systemIndigo, .systemPurple,
    ]

    /// `pixel` / `rainbow-road` — the cells of a coarse grid that the trail
    /// covers. `pixel` fills them with `color`. The rainbow road steps
    /// through its palette, but when the in-progress shape can no longer
    /// reach any rule (`!valid`), the whole trail switches to `color` (= the
    /// resolved no-match colour) so the failure signal still reads even with
    /// the bespoke palette.
    func drawCells(color: NSColor, outline: NSColor?) {
        let palette = trailStyle == .rainbowRoad && valid
            ? Self.rainbowRoadColors : [color]
        let fills = palette.map { $0.withAlphaComponent(0.95) }
        let outlineFill = outline?.withAlphaComponent(0.95)
        let cells = PixelTrail.cells(along: marks(every: PixelTrail.spacing),
                                     width: strokeWidth)
        for (i, cell) in cells.enumerated() {
            // Both rects stay inside the cell's own grid square,
            // so adjacent cells never overdraw each other.
            if let outlineFill {
                outlineFill.setFill()
                NSBezierPath(rect: cell).fill()
            }
            fills[PixelTrail.color(ofCell: i, of: fills.count)].setFill()
            NSBezierPath(rect: outline == nil ? cell : cell.insetBy(dx: 1, dy: 1))
                .fill()
        }
    }

    /// `ascii` — varied glyphs along the path, tinted with the resolved
    /// trail colour. Monospaced font so the rhythm reads as text.
    func drawGlyphs(color: NSColor, outline: NSColor?) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: AsciiTrail.fontSize,
                                               weight: .bold),
            .foregroundColor: color.withAlphaComponent(0.95),
        ]
        // One NSAttributedString per palette entry, so the per-slot draw
        // doesn't re-allocate.
        let glyphs = AsciiTrail.glyphs.map {
            NSAttributedString(string: $0, attributes: attrs)
        }
        // `color-outline` on ascii means **backing rect** (cmatrix
        // feel), not glyph stroke: each glyph gets painted onto a
        // solid block of the outline colour. A black outline + green
        // accent gives the classic Matrix-rain look.
        let backing = outline?.withAlphaComponent(0.95)
        // Monospaced font → every glyph reports the same size.
        let slots = AsciiTrail.slots(along: marks(every: AsciiTrail.spacing),
                                     width: strokeWidth, glyphSize: glyphs[0].size(),
                                     seed: strokeSeed, at: CACurrentMediaTime())
        for slot in slots {
            if let backing {
                backing.setFill()
                NSBezierPath(rect: slot.rect).fill()
            }
            glyphs[slot.glyph].draw(in: slot.rect)
        }
    }

    /// `arrow` — a chain of chevrons, so the trail reads as `-->-->-->`
    /// pointing toward the cursor. Each is a small NSBezierPath instead of
    /// a text glyph so the rotation is per-pixel crisp at any angle.
    func drawChevrons(color: NSColor, outline: NSColor?) {
        let arrow = ArrowTrail(width: strokeWidth)
        let stroke = color.withAlphaComponent(0.95)
        let outlineStroke = outline?.withAlphaComponent(0.95)
        for mark in marks(every: arrow.spacing) {
            let points = arrow.chevron(at: mark)
            let path = NSBezierPath()
            path.move(to: points[0])
            path.line(to: points[1])
            path.line(to: points[2])
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            if let outlineStroke {
                outlineStroke.setStroke()
                path.lineWidth = arrow.lineWidth + 2
                path.stroke()
            }
            stroke.setStroke()
            path.lineWidth = arrow.lineWidth
            path.stroke()
        }
    }

    /// `paws` — `pawprint.fill` SF Symbols walking along the path. Tinted
    /// via `hierarchicalColor` so the trail colour flows through like the
    /// other styles, and dynamic colour modes (`rainbow` / `neon` /
    /// `splatoon`) animate naturally. `outline` (when set) is drawn as a
    /// slightly-larger halo of the same symbol behind the main one.
    func drawPaws(color: NSColor, outline: NSColor?) {
        let paws = PawTrail(width: strokeWidth)
        // Rebuilt every redraw, because dynamic colour modes shift the tint
        // frame-to-frame.
        func symbol(_ tint: NSColor) -> NSImage? {
            let config = NSImage.SymbolConfiguration(
                pointSize: paws.pointSize, weight: .semibold, scale: .medium)
                .applying(.init(hierarchicalColor: tint))
            return NSImage(systemSymbolName: "pawprint.fill",
                           accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
        }
        guard let print = symbol(color) else { return }
        let halo = outline.flatMap(symbol)
        let rect = NSRect(x: -print.size.width / 2, y: -print.size.height / 2,
                          width: print.size.width, height: print.size.height)

        for place in paws.prints(along: marks(every: paws.spacing)) {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let xform = NSAffineTransform()
            xform.translateX(by: place.center.x, yBy: place.center.y)
            xform.rotate(byRadians: place.angle)
            xform.concat()
            halo?.draw(in: rect.insetBy(dx: -paws.outlinePad, dy: -paws.outlinePad))
            print.draw(in: rect)
        }
    }
}
