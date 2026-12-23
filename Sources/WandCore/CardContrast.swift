// Which color an assist card's text takes when the theme's own color cannot
// be read on the card.

import Palette

/// The contrast between an assist card and what is written on it.
///
/// A theme's text color is made for the theme's background, and a card is not
/// always that: the firing card is filled in the match color, and the cards
/// without the blur are black.
public enum CardContrast {

    /// The least contrast a card's text may have: WCAG's floor for large text.
    public static let minimum = 3.0

    /// What the `.menu` blur shows in the dark appearance over a black screen,
    /// read from a capture of the overlay on macOS 26. The screen behind a card
    /// is not known, so black stands for it with and without the blur.
    public static let blurOverBlack = HexColor(0x222525)

    /// The contrast of `color` on a card filled with `fill` over `backdrop`.
    /// The alpha of `color` and of `fill` counts.
    public static func ratio(of color: HexColor, onFill fill: HexColor,
                             over backdrop: HexColor) -> Double {
        let ground = composite(fill, over: backdrop)
        return contrastRatio(composite(color, over: ground), ground)
    }

    /// The color to write with in place of `color`: black or white, whichever
    /// reads better on the card. Nil when `color` reads well enough, so that
    /// the caller keeps drawing with the very color it has.
    public static func replacement(for color: HexColor, onFill fill: HexColor,
                                   over backdrop: HexColor) -> HexColor? {
        guard ratio(of: color, onFill: fill, over: backdrop) < minimum else {
            return nil
        }
        return composite(fill, over: backdrop).bestForeground
    }
}
