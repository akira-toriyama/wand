// Two of the five `[failsafe]` defense layers documented in
// CLAUDE.md's "Safety invariants" section:
//   • button-hold timeout (Layer 1)
//   • Esc emergency-release key (Layer 2)
// See CLAUDE.md and the `[failsafe]` block in the bundled
// `config.toml` for the WHY of each layer; this file just wires them.
//
// Both layers release a held button in one of two ways:
//   • a button the system saw go down: post its mouse-up.
//   • the cast trigger's button: its down was swallowed by wand's own tap,
//     so `CGEventSource.buttonState` reads it as up and there is no down to
//     pair a mouse-up with. The tap ends the stroke instead.

import AppKit
import CoreGraphics
import Foundation
import ScreenCoords
import WandCore

public final class FailsafeMonitor: @unchecked Sendable {

    private let config: FailsafeConfig
    private let cast: MacOSMouseSource
    private var escMonitor: Any?
    private var holdTimer: Timer?
    private var buttonDownSince: [UInt32: Date] = [:]

    public init(config: FailsafeConfig, cast: MacOSMouseSource) {
        self.config = config
        self.cast = cast
    }

    @MainActor
    public func start() {
        installEscMonitor()
        installHoldWatchdog()
        log.line("[failsafe] monitor started "
            + "(mouse-hold-timeout=\(config.mouseHoldTimeoutSec)s, "
            + "emergency-release-key=\(config.emergencyReleaseKey))")
    }

    @MainActor
    public func stop() {
        if let m = escMonitor {
            NSEvent.removeMonitor(m)
            escMonitor = nil
        }
        holdTimer?.invalidate()
        holdTimer = nil
    }

    // Layer 2: emergency release key.

    @MainActor
    private func installEscMonitor() {
        guard let keyCode = keyCode(for: config.emergencyReleaseKey)
        else {
            log.line("[failsafe] unknown emergency-release-key "
                + "\"\(config.emergencyReleaseKey)\" — emergency"
                + " release disabled this session (only \"esc\" is"
                + " currently supported)")
            return
        }
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) {
            [weak self] event in
            guard event.keyCode == keyCode else { return }
            MainActor.assumeIsolated { self?.fireEmergencyRelease() }
        }
    }

    @MainActor
    func fireEmergencyRelease() {
        if let held = cast.strokeHeldFor, cast.abandonStroke() {
            log.line("[failsafe] emergency release fired "
                + "(ended the cast after \(Int(held))s, nothing fires)")
        }
        var released: [String] = []
        for entry in mouseButtons {
            if seenDown(entry.button) {
                postMouseUp(button: entry.button)
                released.append(entry.name)
                buttonDownSince[entry.button.rawValue] = nil
            }
        }
        // Quiet log on idle Esc presses is the signal: an entry means
        // wand had to step in.
        guard !released.isEmpty else { return }
        log.line("[failsafe] emergency release fired "
            + "(released: \(released.joined(separator: ", ")))")
    }

    // Layer 1: button-hold timeout.

    @MainActor
    private func installHoldWatchdog() {
        // Worst-case rescue latency ≈ one tick; clamp 1..5 s so a long
        // user-set timeout doesn't push the rescue past a visibly long
        // wait, and a short one doesn't burn CPU polling.
        let interval = max(
            1.0, min(5.0, Double(config.mouseHoldTimeoutSec) / 6.0))
        holdTimer = Timer.scheduledTimer(
            withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkButtonHold() }
        }
    }

    @MainActor
    func checkButtonHold() {
        if let held = cast.strokeHeldFor,
           held >= Double(config.mouseHoldTimeoutSec) {
            log.line("[failsafe] cast trigger held \(Int(held))s"
                + " (> \(config.mouseHoldTimeoutSec)s)"
                + " — ending the cast, nothing fires")
            cast.abandonStroke()
        }
        let now = Date()
        for entry in mouseButtons {
            let key = entry.button.rawValue
            let down = seenDown(entry.button)
            if down {
                if let since = buttonDownSince[key] {
                    let elapsed = now.timeIntervalSince(since)
                    if elapsed >= Double(config.mouseHoldTimeoutSec) {
                        let msg = "[failsafe] \(entry.name) button held "
                            + "\(Int(elapsed))s"
                            + " (> \(config.mouseHoldTimeoutSec)s)"
                            + " — force-releasing"
                        log.line(msg)
                        postMouseUp(button: entry.button)
                        buttonDownSince[key] = nil
                    }
                } else {
                    buttonDownSince[key] = now
                }
            } else {
                buttonDownSince[key] = nil
            }
        }
    }

    /// Whether the system holds this button as down, so that a mouse-up
    /// would release it. Never true for a button the cast tap swallowed.
    private func seenDown(_ button: CGMouseButton) -> Bool {
        cast.swallowedButton?.cgButtonNumber != Int64(button.rawValue)
            && CGEventSource.buttonState(.combinedSessionState,
                                         button: button)
    }

    /// Precondition: `seenDown(button)`, checked just before the call. An
    /// up for a button that is not down must never be posted.
    @MainActor
    private func postMouseUp(button: CGMouseButton) {
        let type: CGEventType
        switch button {
        case .left:   type = .leftMouseUp
        case .right:  type = .rightMouseUp
        case .center: type = .otherMouseUp
        @unknown default: return
        }
        let cg = cgPoint(fromAppKit: NSEvent.mouseLocation,
                         primaryHeight: NSScreen.primaryHeight)
        guard let event = CGEvent(
            mouseEventSource: nil,
            mouseType: type,
            mouseCursorPosition: cg,
            mouseButton: button) else { return }
        event.post(tap: .cghidEventTap)
    }

    private struct ButtonEntry {
        let button: CGMouseButton
        let name: String
    }
    private let mouseButtons: [ButtonEntry] = [
        ButtonEntry(button: .left,   name: "left"),
        ButtonEntry(button: .right,  name: "right"),
        ButtonEntry(button: .center, name: "middle"),
    ]

    private func keyCode(for name: String) -> UInt16? {
        switch name.lowercased() {
        case "esc", "escape": return 53
        default: return nil
        }
    }
}
