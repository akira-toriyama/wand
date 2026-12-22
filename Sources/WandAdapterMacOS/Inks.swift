// The fixed color sets behind wand's own `neon` and `splatoon` tokens.
// The cast trail (`TrailColorMode`), the fire decal, the burst and the
// tome's rows all pick from them.

import AppKit
import Effects

public enum Inks {

    /// Splatoon-style ink palette — 10 saturated, vivid hues sourced
    /// from a Turf War colour-pair compilation
    /// (https://uto-room.com/color/character/splatoon/). All at near-
    /// 100% saturation so each reads as a distinct team colour against
    /// whatever surface the cursor-anchored fire point lands on. The
    /// set was de-duped from 17 published pairs down to 10 maximally-
    /// distinct hues so consecutive `splatoon` rolls actually look
    /// different.
    public static let splatoon: [NSColor] = [
        NSColor(srgbRed: 0xFA/255.0, green: 0x5B/255.0, blue: 0x00/255.0, alpha: 1),   // orange       #FA5B00
        NSColor(srgbRed: 0xF6/255.0, green: 0xFC/255.0, blue: 0x0B/255.0, alpha: 1),   // yellow       #F6FC0B
        NSColor(srgbRed: 0xA9/255.0, green: 0xDE/255.0, blue: 0x00/255.0, alpha: 1),   // lime         #A9DE00
        NSColor(srgbRed: 0x40/255.0, green: 0xF7/255.0, blue: 0x3E/255.0, alpha: 1),   // neon green   #40F73E
        NSColor(srgbRed: 0x1A/255.0, green: 0xC8/255.0, blue: 0xB4/255.0, alpha: 1),   // peppermint   #1AC8B4
        NSColor(srgbRed: 0x00/255.0, green: 0x32/255.0, blue: 0xFE/255.0, alpha: 1),   // sapphire     #0032FE
        NSColor(srgbRed: 0x60/255.0, green: 0x3B/255.0, blue: 0xFD/255.0, alpha: 1),   // purple       #603BFD
        NSColor(srgbRed: 0xDA/255.0, green: 0x18/255.0, blue: 0xAD/255.0, alpha: 1),   // magenta      #DA18AD
        NSColor(srgbRed: 0xFD/255.0, green: 0x2A/255.0, blue: 0x96/255.0, alpha: 1),   // pink         #FD2A96
        NSColor(srgbRed: 0xE6/255.0, green: 0x40/255.0, blue: 0x72/255.0, alpha: 1),   // coral        #E64072
    ]

    /// Pick a random ink colour from `splatoon`. Re-rolls on each
    /// call so two fires in a row land different hues (the deliberate
    /// "Turf War" feel). Uses `SystemRandomNumberGenerator` for the
    /// pick — the decal's per-fire seed governs the shape, not the
    /// colour.
    public static func randomSplatoon() -> NSColor {
        splatoon.randomElement() ?? .systemBlue
    }

    /// Neon palette for `TrailColorMode.neon` — the shared electric
    /// hue set, DERIVED from sill's `EffectSpec.neon.flash` instead of a
    /// hand-copied literal (atelier block-6 dedup; the old wand array
    /// was a byte-match to facet's `[border] effect = "neon"`, which
    /// sill now owns). One source of truth means a sill neon tweak
    /// reaches wand's trail automatically. wand keeps its own per-frame
    /// `cycle()` interpolation engine — only the DATA is shared.
    public static let neon: [NSColor] = EffectSpec.neon.flash.map { rgb in
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                green:    CGFloat((rgb >> 8) & 0xFF) / 255,
                blue:     CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
