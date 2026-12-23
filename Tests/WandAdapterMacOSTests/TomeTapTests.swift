import CoreGraphics
import XCTest
@testable import WandAdapterMacOS
import WandCore

/// The tome tap against the ups of its own button. Events go straight into
/// the tap's callback body.
@MainActor
final class TomeTapTests: XCTestCase {

    /// Sink for the `@Sendable` handler; the tap calls it synchronously.
    private final class Opened: @unchecked Sendable { var count = 0 }

    private let opened = Opened()

    private func makeSource() -> MacOSTomeSource {
        let source = MacOSTomeSource(trigger: Trigger(button: .middle, modifiers: []))
        source.resolveTarget = { _ in nil }
        source.handler = { [opened] _ in opened.count += 1 }
        return source
    }

    private func event(_ type: CGEventType, _ button: Trigger.Button = .middle,
                       _ flags: CGEventFlags = []) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(
            mouseEventSource: nil, mouseType: type,
            mouseCursorPosition: CGPoint(x: 100, y: 100), mouseButton: .center))
        event.flags = flags
        event.setIntegerValueField(.mouseEventButtonNumber,
                                   value: button.cgButtonNumber)
        return event
    }

    /// Feed one event; true when the tap swallowed it.
    private func send(_ type: CGEventType, _ button: Trigger.Button = .middle,
                      _ flags: CGEventFlags = [],
                      to source: MacOSTomeSource) throws -> Bool {
        source.handle(type: type, event: try event(type, button, flags)) == nil
    }

    func testAPlainMiddleClickOpensTheTomeAndReachesNoApp() throws {
        let source = makeSource()
        XCTAssertTrue(try send(.otherMouseDown, to: source))
        XCTAssertTrue(try send(.otherMouseUp, to: source))
        XCTAssertEqual(opened.count, 1)
    }

    func testAModifiedMiddleClickReachesTheAppWhole() throws {
        let source = makeSource()
        XCTAssertFalse(try send(.otherMouseDown, .middle, .maskCommand, to: source))
        XCTAssertFalse(try send(.otherMouseUp, .middle, .maskCommand, to: source))
        XCTAssertEqual(opened.count, 0)
    }

    /// The up `FailsafeMonitor` posts carries no trace of its sender.
    func testTheFailsafesUpPasses() throws {
        XCTAssertFalse(try send(.otherMouseUp, to: makeSource()))
    }

    /// A side button shares the middle button's event types. Its click
    /// between the trigger's down and up changes nothing for either.
    func testASideButtonPassesAndLeavesThePairAlone() throws {
        let source = makeSource()
        XCTAssertTrue(try send(.otherMouseDown, to: source))
        XCTAssertFalse(try send(.otherMouseDown, .side1, to: source))
        XCTAssertFalse(try send(.otherMouseUp, .side1, to: source))
        XCTAssertTrue(try send(.otherMouseUp, to: source))
    }

    func testAnUpAfterTheTapWasOffPasses() throws {
        for off in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            let source = makeSource()
            XCTAssertTrue(try send(.otherMouseDown, to: source))
            // Not XCTAssertNotNil: it reads the event, which is freed by then.
            XCTAssertFalse(source.handle(type: off, event: try event(.otherMouseUp)) == nil)
            XCTAssertFalse(try send(.otherMouseUp, to: source))
        }
    }

    /// The tap's caller releases an event as often as it retained it. A
    /// retain that comes back with a passed event leaks the event.
    func testAPassedEventComesBackWithoutARetain() throws {
        let source = makeSource()
        for (type, button, flags) in [
            (CGEventType.otherMouseUp, Trigger.Button.middle, CGEventFlags()),
            (.otherMouseDown, .middle, .maskCommand),
            (.otherMouseDown, .side1, []),
            (.tapDisabledByTimeout, .middle, []),
        ] {
            let event = try event(.otherMouseUp, button, flags)
            let before = CFGetRetainCount(event)
            let passed = source.handle(type: type, event: event) != nil
            let after = CFGetRetainCount(event)
            XCTAssertTrue(passed)
            XCTAssertEqual(after, before, "\(type) \(button)")
        }
    }
}
