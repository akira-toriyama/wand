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
    /// (which collapses to no image in the caller's row); logs once so
    /// a typo is visible in `/tmp/wand.log` without spamming every
    /// repaint. Recognised forms:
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
                        tintColor: NSColor? = nil,
                        tintColors: [String] = [],
                        iconChip: Bool = false) -> NSImage? {
        let pt = pt(forFontSize: fontSize)
        return resolve(spec, pointSize: pt,
                       tint: tint, tintColor: tintColor,
                       tintColors: tintColors,
                       iconChip: iconChip)
    }

    /// Lower-level entry point for callers that already have a target
    /// point size (the cast HUD measures its icon column off the
    /// card's font size, not the tome row's). `tintColor` overrides
    /// `tint` / `tintColors` when set — used by callers that have a
    /// live NSColor (e.g. the cast HUD's per-frame card text colour)
    /// rather than a config-string spec.
    static func resolve(_ spec: String,
                        pointSize pt: CGFloat,
                        tint: String = "",
                        tintColor: NSColor? = nil,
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
            //
            // `tintColor` path: the cached SVG carries `isTemplate =
            // true`, and the rows of the tome tint it. NSTextAttachment
            // doesn't apply that auto-tint, so for callers that hand us a live colour (cast
            // HUD card text) we bake the tint into a raster copy.
            // Without this the icon would render fully transparent
            // inside the card — phantom whitespace where a glyph
            // should be.
            if let img = IconSetCache.shared.cached(spec) {
                img.size = NSSize(width: pt, height: pt)
                if let tintColor = tintColor {
                    return tintedRaster(img, pointSize: pt,
                                          color: tintColor)
                }
                return img
            }
            var cfg = NSImage.SymbolConfiguration(
                pointSize: pt, weight: .medium, scale: .large)
            if let tintColor = tintColor {
                cfg = cfg.applying(
                    NSImage.SymbolConfiguration(paletteColors: [tintColor]))
            }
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
            //
            // Real favicons are full-colour PNGs (no `isTemplate`),
            // so they render fine through NSTextAttachment without
            // any tint baking. Only the SF Symbol placeholder needs
            // the same `paletteColors` trick the `SF:` branch uses
            // to stay visible in a card.
            if let host = FaviconCache.host(from: spec),
               let img = FaviconCache.shared.cached(host) {
                img.size = NSSize(width: pt, height: pt)
                return img
            }
            // Placeholder — same SF:globe the row will keep showing
            // when the fetch fails. Built here (rather than via the
            // SF: branch) so the favicon-specific resize is applied
            // consistently with the eventual real favicon.
            var cfg = NSImage.SymbolConfiguration(
                pointSize: pt, weight: .medium, scale: .large)
            if let tintColor = tintColor {
                cfg = cfg.applying(
                    NSImage.SymbolConfiguration(paletteColors: [tintColor]))
            }
            return NSImage(systemSymbolName: "globe",
                            accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
        }

        if spec.hasPrefix("SF:") {
            let name = String(spec.dropFirst(3))
            var cfg = NSImage.SymbolConfiguration(
                pointSize: pt, weight: .medium, scale: .large)
            // Live `NSColor` wins outright — callers using it know the
            // exact frame colour (e.g. dynamic-mode trail / card text)
            // and the resolved hex would only round-trip lossily.
            // Applied via `paletteColors` so the resulting image
            // carries its tint as raster pixels rather than as a
            // template that needs a foreground at draw time — this is
            // what makes the icon visible inside `NSTextAttachment`,
            // which doesn't apply text-foreground to template images.
            if let tintColor = tintColor {
                cfg = cfg.applying(
                    NSImage.SymbolConfiguration(paletteColors: [tintColor]))
            } else if !tintColors.isEmpty {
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

    /// Bake `color` into a template raster image (lucide / phosphor /
    /// tabler / heroicons — anything `IconSetCache` returns flagged
    /// `isTemplate = true`). Returns a fresh, non-template NSImage
    /// sized to the requested pt box.
    ///
    /// Needed for callers that place the icon inside an
    /// `NSTextAttachment` (cast HUD card text): AppKit's auto-tint
    /// path only applies to template images drawn through an
    /// NSImageView / NSButton / NSMenuItem, not through an attachment,
    /// so without this step the icon renders fully transparent and
    /// the column collapses to a phantom whitespace.
    ///
    /// Tome panel callers don't hit this path — they pass
    /// `tintColor == nil` and let the row tint the
    /// template image based on hover state, which is the correct
    /// behaviour there (the icon needs to flip colour on hover).
    private static func tintedRaster(_ template: NSImage,
                                      pointSize pt: CGFloat,
                                      color: NSColor) -> NSImage {
        let size = NSSize(width: pt, height: pt)
        // Resolve dynamic colours (e.g. `NSColor.labelColor`) against
        // the user's effective appearance BEFORE we step into
        // `lockFocus`. Inside a fresh NSImage's drawing context
        // `NSAppearance.current` is unset and the daemon — being
        // `LSUIElement` without a key window — defaults to the system
        // (usually light) appearance for colour resolution. The
        // result is an almost-black tint baked into the raster, which
        // then disappears against the cast card's dark backdrop. The
        // cast HUD overlay window already runs in `darkAqua` so its
        // glyphs and labels look the same regardless of system
        // appearance; matching that here keeps the icon visible
        // alongside them.
        let appearance = NSAppearance(named: .darkAqua)
            ?? NSApp.effectiveAppearance
        var resolved: NSColor = color
        appearance.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.deviceRGB) ?? color
        }
        let baked = NSImage(size: size)
        baked.lockFocus()
        let rect = NSRect(origin: .zero, size: size)
        template.size = size
        template.draw(in: rect,
                      from: .zero,
                      operation: .sourceOver,
                      fraction: 1.0)
        resolved.set()
        rect.fill(using: .sourceAtop)
        baked.unlockFocus()
        return baked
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
        let img = drawn(NSSize(width: pt, height: pt)) { rect in
            if chip {
                // The grey macOS fills a chip with in the dark appearance:
                // 10 % of white, or of the tint.
                (isEmoji ? NSColor.white : .black).withAlphaComponent(0.1).setFill()
                NSBezierPath(roundedRect: rect,
                             xRadius: pt * 0.28, yRadius: pt * 0.28).fill()
            }
            attributed.draw(at: NSPoint(x: (pt - measured.width) / 2,
                                        y: (pt - measured.height) / 2))
        }
        img.isTemplate = !isEmoji
        return img
    }

    /// `icon`, `side` wide, in the middle of an empty square `box`: a symbol is
    /// as wide as the other icons, and may be higher. A template image gets
    /// `templateColor`.
    static func framed(_ icon: NSImage, side: CGFloat, box: CGFloat,
                       templateColor: NSColor) -> NSImage {
        let fit = min(side / max(icon.size.width, 1), box / max(icon.size.height, 1))
        let size = NSSize(width: icon.size.width * fit, height: icon.size.height * fit)
        let color = icon.isTemplate ? templateColor : nil
        let image = drawn(NSSize(width: box, height: box)) { _ in
            // Whole pixels, or the icon is blurred on a 1x screen.
            let pixels = NSGraphicsContext.current.map {
                abs($0.cgContext.convertToDeviceSpace(CGSize(width: 1, height: 1)).height)
            } ?? 1
            draw(icon, in: NSRect(
                x: ((box - size.width) / 2 * pixels).rounded(.down) / pixels,
                y: ((box - size.height) / 2 * pixels).rounded(.up) / pixels,
                width: size.width, height: size.height), color: color)
        }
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
