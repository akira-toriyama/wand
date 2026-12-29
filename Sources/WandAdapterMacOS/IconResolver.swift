// Shared icon-spec → NSImage resolver. Used by:
//   - The tome panel (`[[tome.cursor.item]].icon` on every row)
//   - The cast HUD assist cards (`[[cast.cursor.rule]].icon` on each row)
// Keeping the parser in one place means the same syntax works on both
// surfaces (SF:<name> / emoji / file paths / app:<bundle-id>).

import AppKit
import PaletteKit   // NSColor.parseToken
import WandCore

/// Stateless icon resolver. Every call is independent — no per-row
/// caching beyond what `AppIconCache` already provides for the
/// `app:<bundle-id>` form.
@MainActor
enum IconResolver {

    /// Baseline (font-size 13) icon render size in points. SF Symbols
    /// use this as their `pointSize` with `.medium` weight + `.large`
    /// scale so glyphs fill their bounding box optically — without
    /// `.large` scale, whitespace-heavy symbols (gear, camera, folder)
    /// read as smaller than tight ones (lock, magnifying glass).
    static let baselinePt: CGFloat = 17

    /// Per-call scaled equivalent of `baselinePt`. Callers that have
    /// a live row's font size pass it in so the icon column scales
    /// with the rest of the row.
    static func pt(forFontSize fontSize: Int) -> CGFloat {
        round(baselinePt * CGFloat(fontSize) / 13.0)
    }

    /// Resolve `spec` to a rendered `NSImage`. Returns `nil` on miss
    /// (which collapses to no image in the caller's row), and logs it on
    /// every call, so a typo is visible in `/tmp/wand.log`. Callers keep
    /// the result: a repaint does not resolve again. Recognised forms:
    ///   - `""` (empty) — no icon (callers usually skip this branch)
    ///   - `"app:<bundle-id>"` — installed app icon via `AppIconCache`
    ///   - `"SF:<name>"` — SF Symbol (macOS 11+) with optional `tint`
    ///                     (`hierarchicalColor`) or `tintColors`
    ///                     (multi-colour palette)
    ///   - absolute / `~` / config-relative file path
    ///   - anything else — drawn as a text/emoji glyph (1-2 chars
    ///                     typical), optionally backed by a soft chip
    static func resolve(_ spec: String,
                        fontSize: Int,
                        tint: String = "",
                        tintColors: [String] = [],
                        iconChip: Bool = false) -> NSImage? {
        let pt = pt(forFontSize: fontSize)
        return resolve(spec, pointSize: pt,
                       tint: tint,
                       tintColors: tintColors,
                       iconChip: iconChip)
    }

    /// Lower-level entry point for callers that already have a target
    /// point size: the assist cards, which size their icons off the
    /// card's font and tint a template image themselves.
    static func resolve(_ spec: String,
                        pointSize pt: CGFloat,
                        tint: String = "",
                        tintColors: [String] = [],
                        iconChip: Bool = false) -> NSImage? {
        if spec.hasPrefix("app:") {
            let bid = String(spec.dropFirst(4))
            let (_, img) = AppIconCache.shared.lookup(
                bundleID: bid, iconSize: pt)
            if img == nil {
                log.line("icon-resolver: no installed app for "
                         + "\"\(bid)\" — falling back to no icon")
            }
            return img
        }

        if IconSetCache.matches(spec) {
            // External icon-set hit (lucide / phosphor / tabler /
            // heroicons). Cached hits render immediately; misses
            // fall through to a generic SF Symbol placeholder and
            // the calling row kicks the async download. Sized via
            // `image.size` so the SVG-decoded NSImage matches the
            // surrounding column's footprint.
            if let img = IconSetCache.shared.cached(spec) {
                img.size = NSSize(width: pt, height: pt)
                return img
            }
            let cfg = NSImage.SymbolConfiguration(
                pointSize: pt, weight: .medium, scale: .large)
            return NSImage(systemSymbolName: "square.dashed",
                            accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
        }

        if spec.hasPrefix("favicon:") {
            // Cache hit returns the site icon immediately; misses fall
            // through to the `SF:globe` placeholder below and the
            // calling row kicks the async fetch. Sizing matches the
            // surrounding column so the rendered NSImage lands at the
            // same footprint as an `app:` or SF Symbol icon.
            if let host = FaviconCache.host(from: spec),
               let img = FaviconCache.shared.cached(host) {
                img.size = NSSize(width: pt, height: pt)
                return img
            }
            // Placeholder — same SF:globe the row will keep showing
            // when the fetch fails. Built here (rather than via the
            // SF: branch) so the favicon-specific resize is applied
            // consistently with the eventual real favicon.
            let cfg = NSImage.SymbolConfiguration(
                pointSize: pt, weight: .medium, scale: .large)
            return NSImage(systemSymbolName: "globe",
                            accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
        }

        if spec.hasPrefix("SF:") {
            let name = String(spec.dropFirst(3))
            var cfg = NSImage.SymbolConfiguration(
                pointSize: pt, weight: .medium, scale: .large)
            if !tintColors.isEmpty {
                let resolved: [NSColor] = tintColors.compactMap { spec in
                    if let c = NSColor.parseToken(spec) { return c }
                    log.line("icon-resolver: unknown tint-colors entry "
                             + "\"\(spec)\" on SF Symbol — skipped")
                    return nil
                }
                if !resolved.isEmpty {
                    cfg = cfg.applying(
                        NSImage.SymbolConfiguration(paletteColors: resolved))
                }
            } else if !tint.isEmpty {
                if let c = NSColor.parseToken(tint) {
                    cfg = cfg.applying(
                        NSImage.SymbolConfiguration(hierarchicalColor: c))
                } else {
                    log.line("icon-resolver: unknown tint \"\(tint)\" "
                             + "on SF Symbol — falling back to no tint")
                }
            }
            guard let img = NSImage(systemSymbolName: name,
                                     accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg) else {
                log.line("icon-resolver: unknown SF Symbol \"\(name)\" "
                         + "in item icon — falling back to no icon")
                return nil
            }
            return img
        }

        let looksLikePath = spec.hasPrefix("/")
            || spec.hasPrefix("~")
            || spec.contains("/")
            || spec.hasSuffix(".png")
            || spec.hasSuffix(".jpg")
            || spec.hasSuffix(".jpeg")
            || spec.hasSuffix(".gif")
            || spec.hasSuffix(".tiff")
            || spec.hasSuffix(".icns")
        if looksLikePath {
            let path = resolvePath(spec)
            guard let img = NSImage(contentsOfFile: path) else {
                log.line("icon-resolver: could not load item icon "
                         + "from \(path) — falling back to no icon")
                return nil
            }
            img.size = NSSize(width: pt, height: pt)
            return img
        }

        return textIcon(spec, pointSize: pt, chip: iconChip)
    }

    private static func resolvePath(_ spec: String) -> String {
        if spec.hasPrefix("/") { return spec }
        if spec.hasPrefix("~") {
            return (spec as NSString).expandingTildeInPath
        }
        // Relative — resolve against the config file's directory.
        let configDir = (WandConfig.path as NSString)
            .deletingLastPathComponent
        return "\(configDir)/\(spec)"
    }

    /// Emoji, or one or two letters. Letters come as a template image, so the
    /// row tints them like a symbol, chip included.
    private static func textIcon(_ text: String,
                                  pointSize pt: CGFloat,
                                  chip: Bool) -> NSImage? {
        // Shrink the glyph slightly when sitting on a chip so the
        // padding reads as deliberate rather than cramped.
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: chip ? pt * 0.72 : pt * 0.85),
        ])
        let measured = attributed.size()
        guard measured.width > 0 && measured.height > 0 else { return nil }
        let isEmoji = text.unicodeScalars.contains {
            // U+FE0F asks for the emoji form of a character that also has a
            // plain one ("✂️").
            $0.properties.isEmojiPresentation || $0.value == 0xFE0F
        }
        // Behind an emoji, the grey macOS fills a chip with in the system's own
        // setting, the one color of the tome that follows it: 10 % of black or of
        // white. Behind letters, 10 % of their tint.
        var chipColor = NSColor.black.withAlphaComponent(0.1)
        if isEmoji {
            NSApplication.shared.effectiveAppearance.performAsCurrentDrawingAppearance {
                chipColor = NSColor.quaternaryLabelColor.usingColorSpace(.sRGB) ?? chipColor
            }
        }
        let img = drawn(NSSize(width: pt, height: pt)) { [chipColor] rect in
            if chip {
                chipColor.setFill()
                NSBezierPath(roundedRect: rect,
                             xRadius: pt * 0.28, yRadius: pt * 0.28).fill()
            }
            attributed.draw(at: NSPoint(x: (pt - measured.width) / 2,
                                        y: (pt - measured.height) / 2))
        }
        img.isTemplate = !isEmoji
        return img
    }

    /// `icon` on a canvas of `size`, where an `NSImageView` of `side` puts it that
    /// stands `x` from the left and in the middle of the height. Its dynamic
    /// colors are those of `appearance`; a template stays one, unless it is drawn
    /// in `ink`.
    ///
    /// The view fits the image into its frame, and the frame of a symbol is
    /// larger than `side`, by what stands out of the symbol's alignment rect. So a
    /// symbol is as wide as `side`, and a narrow one (`key`) is taller than that.
    static func framed(_ icon: NSImage, side: CGFloat, on size: NSSize, x: CGFloat,
                       ink: NSColor? = nil, in appearance: NSAppearance.Name) -> NSImage {
        let inner = icon.alignmentRect
        let frame = NSRect(x: x - inner.minX, y: (size.height - side) / 2 - inner.minY,
                           width: side + icon.size.width - inner.width,
                           height: side + icon.size.height - inner.height)
        let fit = min(frame.width / max(icon.size.width, 1),
                      frame.height / max(icon.size.height, 1))
        let drawnSize = NSSize(width: icon.size.width * fit, height: icon.size.height * fit)
        // In whole points from the corner of the frame, which is on a whole pixel.
        let inset = NSPoint(x: ((frame.width - drawnSize.width) / 2).rounded(),
                            y: ((frame.height - drawnSize.height) / 2).rounded())
        let color = icon.isTemplate ? ink ?? .black : nil
        let image = drawn(size) { _ in
            let pixels = NSGraphicsContext.current.map {
                abs($0.cgContext.convertToDeviceSpace(CGSize(width: 1, height: 1)).height)
            } ?? 1
            NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                draw(icon, in: NSRect(
                    origin: NSPoint(
                        x: (frame.minX * pixels + 0.5).rounded(.down) / pixels + inset.x,
                        y: (frame.minY * pixels + 0.5).rounded(.down) / pixels + inset.y),
                    size: drawnSize), color: color)
            }
        }
        image.isTemplate = icon.isTemplate && ink == nil
        image.accessibilityDescription = icon.accessibilityDescription
        return image
    }

    /// Draws `image`; with a `color`, its shape in that color.
    nonisolated static func draw(_ image: NSImage, in rect: NSRect, color: NSColor?) {
        guard let color, let context = NSGraphicsContext.current?.cgContext else {
            return image.draw(in: rect)
        }
        // In a layer of its own: `sourceIn` colors what is below the image too.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(in: rect)
        color.setFill()
        rect.fill(using: .sourceIn)
        context.endTransparencyLayer()
    }

    /// An image that draws itself at the scale of each screen it is on.
    /// `nonisolated`: AppKit may call `draw` on another thread, and a closure
    /// that belongs to the main actor would trap there.
    nonisolated static func drawn(
        _ size: NSSize, _ draw: @escaping (NSRect) -> Void
    ) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            draw(rect)
            return true
        }
    }

    /// Fetches the web icon of `spec` if it is not in the cache, and calls
    /// `landed` once `resolve` can return it. A failed fetch keeps the
    /// placeholder.
    static func fetchMissing(_ spec: String, landed: @escaping @MainActor () -> Void) {
        let completion: @MainActor (NSImage?) -> Void = { if $0 != nil { landed() } }
        if spec.hasPrefix("favicon:") {
            guard let host = FaviconCache.host(from: spec),
                  FaviconCache.shared.cached(host) == nil else { return }
            FaviconCache.shared.loadOrFetch(host, completion: completion)
        } else if IconSetCache.matches(spec), IconSetCache.shared.cached(spec) == nil {
            IconSetCache.shared.loadOrFetch(spec, completion: completion)
        }
    }
}
