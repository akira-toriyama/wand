// What the user sees during a cast: the trail, the assist cards, the badge and
// the no-match banner. This file owns the windows and the time; the rest is
//
//   CastLook       `[cast.overlay]` and the theme, as colors and numbers
//   CastScene      what is on the screen and until when (a value)
//   CastTrailView  the trail and the banner
//   CastCardView   the cards and the badge
//
// Places, sizes and motion that need no AppKit are in WandCore (`CastTrail`,
// `CastHUD`). Points are CG global, as the event tap reports them; each
// display's view subtracts its own origin.

import AppKit
import ScreenCoords
import SwiftUI
import ThemeKit
import ThemeKitUI
import WandCore

/// One window per display, because macOS draws a window on one display only.
/// The windows stay up while the overlay is enabled, and are empty between
/// strokes.
@MainActor
public final class CastOverlay {
    private(set) var scene: CastScene
    private var isEnabled: Bool
    private var windows: [(display: CGRect, shell: OverlayShell<CastView>)] = []
    private let displayChanges = ScreenReconfigGlue()
    /// Waits for the next moment at which something leaves the screen by
    /// itself.
    private var settling: Task<Void, Never>?

    public init(_ cfg: WandConfig) {
        scene = CastScene(look: CastLook(cfg))
        isEnabled = cfg.overlay.enabled
        arrange()
        displayChanges.start { [weak self] in self?.arrange() }
    }

    isolated deinit {
        settling?.cancel()
        for window in windows { window.shell.hide() }
    }

    /// Reflect a changed config. `[cast.overlay].enabled` turned on needs a
    /// restart when the daemon started without an overlay: there is none to
    /// tell.
    public func applyConfig(_ cfg: WandConfig) {
        scene.look = CastLook(cfg)
        isEnabled = cfg.overlay.enabled
        arrange()
    }

    /// The icon of the window that the stroke acts on. It comes before the
    /// stroke's first point.
    public func setOriginIcon(_ icon: NSImage?) {
        scene.start(icon: icon)
        draw()
    }

    /// Append one point of the stroke. The trail has the match color while
    /// `valid`. `hint` is nil before the first direction.
    public func addPoint(_ point: CGPoint, valid: Bool, hint: CastHint?) {
        scene.append(point, valid: valid, hint: hint, on: windows.map(\.display), at: now)
        draw()
    }

    /// The stroke ended.
    public func clear() {
        scene.end(at: now)
        draw()
    }

    // MARK: - Windows

    /// The clock of the views' timelines.
    private var now: TimeInterval { Date.timeIntervalSinceReferenceDate }

    /// Have one window at each display's place.
    private func arrange() {
        let screens = isEnabled ? NSScreen.screens.map(\.frame) : []
        for window in windows.dropFirst(screens.count) { window.shell.hide() }
        windows = screens.enumerated().map { i, frame in
            let shell = i < windows.count ? windows[i].shell : Self.makeShell()
            shell.show(at: frame)
            return (cgRect(fromAppKit: frame, primaryHeight: NSScreen.primaryHeight), shell)
        }
        draw()
    }

    private static func makeShell() -> OverlayShell<CastView> {
        let shell = OverlayShell(level: .screenSaver, rootView: CastView(scene: nil, display: .zero))
        shell.panel.appearance = CastLook.appearance
        return shell
    }

    private func draw() {
        for window in windows {
            window.shell.rootView = CastView(
                scene: scene.isEmpty ? nil : scene, display: window.display)
        }
        settling?.cancel()
        settling = scene.settlesAt.map { end in
            Task { [weak self] in
                guard let wait = self.map({ end - $0.now }) else { return }
                try? await Task.sleep(for: .seconds(max(0, wait)))
                guard !Task.isCancelled, let self else { return }
                self.scene.settle(at: max(end, self.now))
                self.draw()
            }
        }
    }

    /// Draws a stroke once in a window that nobody sees. The first drawing of a
    /// process compiles Metal shaders and loads the material, on the thread
    /// that the event tap runs on. In a VM that took over a second, and macOS
    /// disabled the tap in the middle of the user's first stroke.
    public func warmUp() {
        guard let screen = NSScreen.screens.first?.frame else { return }
        let display = CGRect(origin: .zero, size: screen.size)
        var sample = CastScene(look: scene.look)
        sample.start(icon: NSWorkspace.shared.icon(for: .application))
        for y in stride(from: 0.0, through: 60, by: 20) {
            sample.append(CGPoint(x: display.midX, y: display.midY + y), valid: true,
                          hint: CastHint(rows: [
                              .init(suffix: [], name: "wand", icon: "SF:circle"),
                              .init(suffix: [.left], name: "wand", icon: "SF:circle")]),
                          on: [display], at: now)
        }
        let shell = Self.makeShell()
        shell.rootView = CastView(scene: sample, display: display)
        shell.panel.alphaValue = 0
        shell.show(at: screen)
        Task {
            try? await Task.sleep(for: .seconds(1))
            shell.hide()
        }
    }
}
