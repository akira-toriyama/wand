// The look of one tome: the `[tome.*]` settings and the colors that every
// level of the cascade shares. Core stays AppKit-free, so its palette is
// resolved to colors here.

import AppKit
import Effects      // LinePet, EffectSpec.rainbow (re-exports Palette)
import Palette
import PaletteKit
import SwiftUI
import ThemeKitUI
import WandCore

/// One value for the whole cascade. `openChild` hands it on as it is, so a
/// child panel cannot miss a setting.
struct TomeLook {
    var fontSize = 13
    var shortcutBadge = true
    var iconChip = true
    var openAnim: TomeOpenAnim = .off
    var closeAnim: TomeCloseAnim = .off
    var border: TomeBorder = .off
    var borderCycleMs = 4000
    var borderWidth = 2
    var shadow = false
    var linePets: [LinePet] = []
    /// The rows and the backdrop. Their type and their greys are the system's in
    /// every theme: a theme colors the titles, the fill under the pointer and
    /// the backdrop.
    let palette: ResolvedPalette
    /// The row context menu: the same colors, in the theme's own type.
    let menuPalette: ResolvedPalette
    /// The fill under the pointer in a toolbar.
    let accent: NSColor
    /// The text on it; nil: white, or what an ink of the entry's own asks for.
    private let accentText: NSColor?
    /// Each entry gets an ink of its own (`[tome].theme = "splatoon"`).
    let rollsInk: Bool
    /// The theme has no background of its own, so the rows stand on the blur.
    /// macOS has greys of their own there, and adds them to what is below.
    let isOnBlur: Bool

    @MainActor
    init(theme: TomeThemePalette = TomeThemePalette(), named name: String = "system") {
        // `neon` and `splatoon` are wand's own and not in sill's catalog. What
        // they leave open, the context menu has from `terminal`.
        let base = resolve(paletteFor(name) ?? Theme.terminal.spec)
        rollsInk = theme.accentColor.lowercased() == "splatoon"
        let themed = NSColor.parseToken(theme.accentColor)
        accent = themed ?? .controlAccentColor
        accentText = NSColor.parseToken(theme.accentTextColor)
        let background = NSColor.parseToken(theme.backgroundColor)
        isOnBlur = background == nil
        menuPalette = base.with(
            background: .some(background ?? base.background),
            foreground: NSColor.parseToken(theme.textColor),
            primary: themed,
            selection: themed?.withAlphaComponent(0.18))
        // The list would draw its separators from edge to edge, and a line below
        // each section title, both in `border`. The tome has only separators,
        // which `TomeLevelView` draws.
        palette = menuPalette.with(
            background: .some(background), muted: .secondaryLabelColor,
            border: .clear, font: .system, backgroundAlpha: .some(nil))
    }

    /// The text of a toolbar button on `fill`, the ink of its own or `accent`.
    /// White stays on inks that sill's rule (`bestContrast`) puts black on.
    func accentText(on fill: NSColor, isInk: Bool) -> NSColor {
        if let accentText { return accentText }
        guard isInk, let c = fill.usingColorSpace(.sRGB) else { return .white }
        // BT.601 luma: only the bright inks (yellow, lime, the greens) get black.
        let luma = 0.299 * c.redComponent + 0.587 * c.greenComponent
            + 0.114 * c.blueComponent
        return luma > 0.55 ? .black : .white
    }

    /// The tome is dark whatever the system's setting.
    static var appearance: NSAppearance? { NSAppearance(named: .darkAqua) }

    /// The appearance that what stands on the backdrop has its colors from.
    var inkAppearance: NSAppearance.Name { isOnBlur ? .vibrantDark : .darkAqua }

    /// `grey` added to `fill`, as the list adds it (`plusLighter`).
    func sum(of grey: NSColor, and fill: NSColor) -> NSColor {
        guard let grey = grey.usingColorSpace(.sRGB),
              let fill = fixed(fill).usingColorSpace(.sRGB) else { return grey }
        func add(_ a: CGFloat, _ b: CGFloat) -> CGFloat { min(1, a * grey.alphaComponent + b) }
        return NSColor(srgbRed: add(grey.redComponent, fill.redComponent),
                       green: add(grey.greenComponent, fill.greenComponent),
                       blue: add(grey.blueComponent, fill.blueComponent), alpha: 1)
    }

    /// `color` as the tome shows it, for a place that takes no dynamic color.
    func fixed(_ color: NSColor) -> NSColor {
        var fixed = color
        NSAppearance(named: inkAppearance)?.performAsCurrentDrawingAppearance {
            fixed = color.usingColorSpace(.sRGB) ?? color
        }
        return fixed
    }

    /// `font-size` against the size the row metrics are made for.
    var scale: CGFloat { CGFloat(fontSize) / CGFloat(TypeRole.body.token.pt) }
    var petScale: CGFloat { max(1, scale) }
    /// Around the panel's surface: the room for the outer half of the pets.
    var outerMargin: CGFloat { linePets.isEmpty ? 0 : (14 * petScale).rounded() }

    /// Left of the icon of a list row, in the box that sill has for it.
    static let iconMargin: CGFloat = 4

    @MainActor var listStyle: ThemedListStyle {
        var style = ThemedListStyle()
        // Room around the icon for a tall symbol. `box` is odd or even as the row
        // is, so that it stands on whole pixels, and the icon in it is where
        // `IconResolver.framed` puts it.
        let side = IconResolver.pt(forFontSize: fontSize)
        let row = (26 * scale).rounded()
        let box = side + 2 * Self.iconMargin
            + (row - side).truncatingRemainder(dividingBy: 2).magnitude
        // The rows, the icons and the titles grow with `font-size`. What is
        // around them, the second lines and the section headers do not.
        style.sizes = [
            \.twoLineRow: (38 * scale).rounded(), \.twoLineTop: 4, \.lineGap: 1,
            \.header1: 22, \.headerInset: 13, \.headerTracking: 0,
            \.separatorBand: 7, \.roundedRadius: 5,
            \.leadingInset: 11 - Self.iconMargin, \.imageBox: box, \.iconGlyph: box,
            \.gapImageToText: 8 - (box - side - Self.iconMargin), \.trailingInset: 10,
        ]
        style.types = [
            .sectionHeader: TypeToken(10, .semibold), .secondaryBody: TypeToken(11, .regular),
        ]
        style.accentSecondaryStrength = 0.85
        style.highlightsDragGhost = true
        style.tiltsDragGhost = false
        style.insertionLineInset = 7
        // A drag looks as AppKit's own does: the card is a picture of the row, held
        // where it was grabbed.
        style.dragGhostInset = 0
        style.dragGhostScale = 5.0 / 6
        style.dragGhostOpacity = 0.91
        style.holdsDragGhostWhereGrabbed = true
        style.liftedRowOpacity = 0.5
        style.insertionLineStaysInPointedRow = true
        style.usesVibrantInks = isOnBlur
        style.density = .compact
        style.rowScale = scale
        style.selectionMode = .none
        style.selectionInk = .solidAccent
        style.roundedSelection = true
        style.dragMode = .reorderBetween
        style.showsReorderGrip = false
        style.takesKeyboardFocus = false
        style.vendsRowAXElements = true
        // The subtitle and the shortcut stay readable next to the title.
        style.flattensRowAXChildren = false
        return style
    }
}

/// Per-kind stroke colour for non-animated `TomeBorder` cases.
/// Lives in the adapter (Core stays AppKit-free). `.off` and
/// `.rainbow` are handled by their own code paths and never query
/// this — they trap with a clear message if the switch is ever
/// reached out-of-context.
extension TomeBorder {
    @MainActor
    var staticColor: NSColor {
        switch self {
        case .terminal:  return NSColor(srgbRed: 0x22 / 255.0,
                                         green: 0xc5 / 255.0,
                                         blue:  0x5e / 255.0, alpha: 1)
        case .neon:      return NSColor(srgbRed: 0x22 / 255.0,
                                         green: 0xd3 / 255.0,
                                         blue:  0xee / 255.0, alpha: 1)
        case .splatoon:  return NSColor(srgbRed: 0xbf / 255.0,
                                         green: 0xff / 255.0,
                                         blue:  0x00 / 255.0, alpha: 1)
        case .mono:      return .white
        case .vapor:     return NSColor(srgbRed: 0xff / 255.0,
                                         green: 0x79 / 255.0,
                                         blue:  0xc6 / 255.0, alpha: 1)
        case .chomp:    return NSColor(srgbRed: 0xff / 255.0,
                                         green: 0xea / 255.0,
                                         blue:  0x00 / 255.0, alpha: 1)
        case .off, .rainbow:
            // Animated kinds (`.rainbow`) + the off case carry their
            // colour another way. Reaching here means the caller
            // used the wrong accessor — fall back loudly rather than
            // render a silent mystery colour.
            assertionFailure(
                "TomeBorder.staticColor accessed for \(self)")
            return .controlAccentColor
        }
    }
}
