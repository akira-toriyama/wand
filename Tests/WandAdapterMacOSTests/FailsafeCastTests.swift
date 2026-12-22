import CoreGraphics
import XCTest
@testable import WandAdapterMacOS
import WandCore

/// The failsafe's two layers against a cast in progress. The cast tap
/// swallows its trigger's down, so the system reads the button as up and
/// the monitor cannot see it held: the tap has to end the stroke.
///
/// Events go straight into the tap's callback body. Every stroke here is
/// long enough to be recognised, because a short one replays a real click.
@MainActor
final class FailsafeCastTests: XCTestCase {

    /// Sink for the `@Sendable` handler; the tap calls it synchronously.
    private final class Fired: @unchecked Sendable { var count = 0 }

    private let fired = Fired()
    private var trailEnds = 0

    private func makeSource(_ button: Trigger.Button = .right) -> MacOSMouseSource {
        let source = MacOSMouseSource(
            trigger: Trigger(button: button, modifiers: []), minStrokePx: 16)
        source.resolveTarget = { _ in
            Target(pid: 1, bundleID: "com.example.app", title: "",
                   frame: .zero, windowID: 1)
        }
        source.onStrokeEnd = { [unowned self] in trailEnds += 1 }
        source.handler = { [fired] _ in fired.count += 1 }
        return source
    }

    private func monitor(_ source: MacOSMouseSource,
                         timeout: Int) -> FailsafeMonitor {
        FailsafeMonitor(config: FailsafeConfig(mouseHoldTimeoutSec: timeout),
                        cast: source)
    }

    /// Feed one event; true when the tap swallowed it.
    @discardableResult
    private func send(_ type: CGEventType, x: CGFloat,
                      _ button: Trigger.Button = .right,
                      to source: MacOSMouseSource) throws -> Bool {
        let event = try XCTUnwrap(CGEvent(
            mouseEventSource: nil, mouseType: type,
            mouseCursorPosition: CGPoint(x: x, y: 100), mouseButton: .right))
        event.flags = []
        event.setIntegerValueField(.mouseEventButtonNumber,
                                   value: button.cgButtonNumber)
        return source.handle(type: type, event: event) == nil
    }

    /// Down, then 200 px to the right, button still held.
    private func hold(_ source: MacOSMouseSource,
                      _ button: Trigger.Button = .right) throws {
        XCTAssertTrue(try send(button.downUpTypes.down, x: 100, button, to: source))
        for x in stride(from: 110, through: 300, by: 10) {
            XCTAssertTrue(try send(.mouseMoved, x: CGFloat(x), to: source))
        }
    }

    /// The button is still down: motion reaches the apps again, and the
    /// real up passes through without firing.
    private func assertEnded(_ source: MacOSMouseSource,
                             _ button: Trigger.Button = .right) throws {
        XCTAssertEqual(trailEnds, 1, "the trail clears at once")
        XCTAssertFalse(try send(.mouseMoved, x: 310, to: source))
        XCTAssertFalse(try send(button.downUpTypes.up, x: 310, button, to: source))
        XCTAssertEqual(fired.count, 0)
    }

    func testTimeoutEndsTheStrokeAndFiresNothing() throws {
        let source = makeSource()
        try hold(source)
        monitor(source, timeout: 0).checkButtonHold()
        try assertEnded(source)
    }

    func testEscEndsTheStrokeAndFiresNothing() throws {
        let source = makeSource()
        try hold(source)
        monitor(source, timeout: 30).fireEmergencyRelease()
        try assertEnded(source)
    }

    /// A side button is in none of the buttons the monitor polls.
    func testBothLayersEndASideButtonStroke() throws {
        let timedOut = makeSource(.side1)
        try hold(timedOut, .side1)
        monitor(timedOut, timeout: 0).checkButtonHold()
        try assertEnded(timedOut, .side1)

        trailEnds = 0
        let escaped = makeSource(.side2)
        try hold(escaped, .side2)
        monitor(escaped, timeout: 30).fireEmergencyRelease()
        try assertEnded(escaped, .side2)
    }

    /// Before the timeout the stroke goes on, and it still fires.
    func testAStrokeWithinTheTimeoutFires() throws {
        let source = makeSource()
        try hold(source)
        monitor(source, timeout: 30).checkButtonHold()
        XCTAssertEqual(trailEnds, 0)
        XCTAssertTrue(try send(.rightMouseUp, x: 300, to: source))
        XCTAssertEqual(fired.count, 1)
    }

    /// The monitor must not post a mouse-up for a button whose down was
    /// swallowed, for as long as it is held, the ended stroke included.
    func testTheSwallowedButtonIsKnownUntilItsUp() throws {
        let source = makeSource()
        XCTAssertNil(source.swallowedButton)
        try hold(source)
        XCTAssertEqual(source.swallowedButton, .right)
        monitor(source, timeout: 0).checkButtonHold()
        XCTAssertEqual(source.swallowedButton, .right)
        try send(.rightMouseUp, x: 300, to: source)
        XCTAssertNil(source.swallowedButton)
    }
}
