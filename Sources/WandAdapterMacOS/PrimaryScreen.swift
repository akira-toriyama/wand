import AppKit

extension NSScreen {
    /// The `primaryHeight` that sill's `ScreenCoords` functions take: the
    /// height of the screen whose frame has its origin at (0, 0). 0 when no
    /// display is connected.
    ///
    /// Not `NSScreen.main`, which is the screen of the key window: with it,
    /// the conversion is wrong whenever that screen is not the primary one.
    public static var primaryHeight: CGFloat {
        screens.first { $0.frame.origin == .zero }?.frame.height ?? 0
    }
}
