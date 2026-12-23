// Tome trigger — a separate CGEventTap masking only the
// configured button's down/up. Sibling to MacOSMouseSource (which
// owns the gesture tap); two taps coexist on the same daemon so the
// gesture's right-button-drag and the tome's middle-click never
// fight over a single mask.
//
// We consume BOTH down and up of a click that opens the tome: if we ate
// the down but let the up through, the foreground app would see a
// phantom mouse-up without a paired down and confuse its own click
// tracking. Every other up of the button passes (`ButtonSwallow`): an
// up without its app-side down is noise, a down without its up is a
// button that stays pressed.

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import WandCore

public final class MacOSTomeSource: TomeSource, @unchecked Sendable {

    private let trigger: Trigger
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Set by `start`; tests set it alone, to install no tap.
    var handler: (@Sendable (TomeEvent) -> Void)?
    private var swallow = ButtonSwallow()

    /// The one target lookup. A property only so that tests, which run
    /// without the Accessibility grant, can stand in a target.
    var resolveTarget: (CGPoint) -> Target? = AXTarget.resolveAt(point:)

    // Precomputed at init so the hot-path callback doesn't rebuild
    // them per event. Trigger is immutable post-init (a config
    // change needs a daemon restart, surfaced as pending-restart),
    // so caching is safe.
    private let expectedFlags: CGEventFlags
    private let wantButton: Int64
    private let downType: CGEventType
    private let upType: CGEventType

    public init(trigger: Trigger) {
        self.trigger = trigger
        self.expectedFlags = CGModifier.flags(trigger.modifiers)
        self.wantButton = trigger.button.cgButtonNumber
        let (d, u) = trigger.button.downUpTypes
        self.downType = d
        self.upType = u
    }

    /// Cheap probe — install a listen-only tap and tear it down. Used
    /// by `wand config --doctor` to confirm the tome tap path works
    /// without touching the real handler.
    public static func canInstallTap(trigger: Trigger) -> Bool {
        let mask = trigger.button.downUpMask
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, _, e, _ in Unmanaged.passUnretained(e) },
            userInfo: nil
        ) else { return false }
        CGEvent.tapEnable(tap: tap, enable: false)
        return true
    }

    public func start(_ handler: @escaping @Sendable (TomeEvent) -> Void) {
        self.handler = handler

        let mask = trigger.button.downUpMask
        let info = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<MacOSTomeSource>
                    .fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: info
        ) else {
            log.line("tome-tap: tapCreate failed — is Accessibility "
                     + "granted? (System Settings → Privacy & Security)")
            return
        }
        let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = src
        log.line("tome-tap: installed (button=\(trigger.button.rawValue), "
                 + "mods=\(trigger.modifiers.map(\.rawValue).sorted()))")
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        handler = nil
    }

    public func updateConfig(_ cfg: WandConfig) {
        // No-op: trigger is immutable post-init (changing it needs a
        // fresh tapCreate, which is a daemon restart). The Controller
        // logs the mismatch on reload and surfaces it as
        // `pending-restart` in `daemon --show`.
    }

    /// The tap callback's body; internal so tests can feed it events
    /// without a tap.
    func handle(type: CGEventType,
                event: CGEvent) -> Unmanaged<CGEvent>? {
        // The tap is auto-disabled on timeout or user-input throttling;
        // re-arm so the next click still fires the menu.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            _ = swallow.swallows(.tapDisabled)
            log.line("tome-tap: re-enabled after disable (\(type.rawValue))")
            return Unmanaged.passUnretained(event)
        }

        if type == downType {
            // `.otherMouseDown` covers middle / side1 / side2 — filter
            // by button number so a side-button click doesn't fire a
            // middle-configured menu (and vice versa).
            guard matchesConfiguredButton(event) else {
                return Unmanaged.passUnretained(event)
            }
            // Modifier gate — only fire when the configured modifiers
            // match exactly. An empty `modifiers` requires NO modifier
            // is held (a plain middle-click), so accidentally Cmd-
            // clicking still passes through to the app.
            guard swallow.swallows(
                .down(ours: event.matches(expectedFlags: expectedFlags)))
            else {
                return Unmanaged.passUnretained(event)
            }

            let point = event.location  // CG global, Y-down
            // Resolve the target AT THE MOMENT of the click — same
            // cursor-anchored invariant as the gesture path. The menu
            // closes before the user can move to another window, so
            // by the time an action dispatches focus may have moved;
            // we still act on the original target.
            //
            // When AX resolution fails (Dock / menu bar / Desktop
            // background — no window beneath the cursor), fall back
            // to a `bundleID = ""` sentinel target. The Matcher's
            // glob still passes `apps = ["*"]` items (truly global
            // entries like Spotlight / Lock / Open Terminal) and
            // filters out app-specific ones. The app-icon header
            // collapses to nothing because no NSRunningApplication
            // resolves under the empty bundle id. Result: middle-
            // click on Desktop shows the global subset of the menu
            // instead of being silently suppressed.
            let target = resolveTarget(point)
                ?? Target(pid: 0, bundleID: "",
                          title: "", frame: .zero, windowID: 0)
            log.line("tome-tap: down at \(point) → "
                     + (target.bundleID.isEmpty
                        ? "no AX target (Dock / menu bar / desktop) "
                          + "— global items only"
                        : target.bundleID))
            handler?(TomeEvent(point: point, target: target))
            return nil  // consume — don't let the foreground app see it
        }

        if type == upType, matchesConfiguredButton(event),
           swallow.swallows(.up) {
            return nil
        }

        return Unmanaged.passUnretained(event)
    }

    /// `.otherMouseDown` carries middle / side1 / side2; the trigger
    /// button's number filters to the one we care about.
    private func matchesConfiguredButton(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.mouseEventButtonNumber) == wantButton
    }
}
