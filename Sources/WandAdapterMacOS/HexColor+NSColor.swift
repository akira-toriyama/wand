import AppKit
import Palette

extension HexColor {
    /// The sRGB value of `color` in the current drawing appearance; nil for a
    /// pattern, which has none.
    init?(_ color: NSColor) {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        self.init(byte(c.redComponent) << 16 | byte(c.greenComponent) << 8
                    | byte(c.blueComponent),
                  Double(c.alphaComponent))
    }
}
