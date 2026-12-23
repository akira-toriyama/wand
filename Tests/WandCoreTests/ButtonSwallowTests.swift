import XCTest
import WandCore

/// Whoever saw a button go down must see it come up. `ButtonSwallow` may
/// answer true for an up only when it answered true for that up's down.
final class ButtonSwallowTests: XCTestCase {

    /// What the tap swallows of `events`, in order.
    private func run(_ events: [ButtonSwallow.Event]) -> [Bool] {
        var swallow = ButtonSwallow()
        return events.map { swallow.swallows($0) }
    }

    func testTheTriggersClickIsSwallowedWhole() {
        XCTAssertEqual(run([.down(ours: true), .up]), [true, true])
    }

    /// Cmd + middle-click, with a trigger that has no modifier.
    func testAClickTheTriggerRefusesPassesWhole() {
        XCTAssertEqual(run([.down(ours: false), .up]), [false, false])
    }

    /// The failsafe posts an up for a button whose down the tap let through
    /// earlier, or never saw.
    func testAnUpWithoutADownPasses() {
        XCTAssertEqual(run([.up]), [false])
    }

    /// One swallowed down accounts for one up. The next is someone else's.
    func testASecondUpPasses() {
        XCTAssertEqual(run([.down(ours: true), .up, .up]), [true, true, false])
    }

    func testClicksDoNotLeakIntoEachOther() {
        XCTAssertEqual(
            run([.down(ours: true), .up, .down(ours: false), .up,
                 .down(ours: true), .up]),
            [true, true, false, false, true, true])
    }

    /// The up of a swallowed down got lost; the next down passed.
    func testALostUpIsNotTakenFromTheNextClick() {
        XCTAssertEqual(run([.down(ours: true), .down(ours: false), .up]),
                       [true, false, false])
    }

    /// While the tap was off, the swallowed down's up went by and the next
    /// click went down. That click's up belongs to the apps.
    func testAnUpAfterTheTapWasOffPasses() {
        XCTAssertEqual(run([.down(ours: true), .tapDisabled, .up]),
                       [true, false, false])
    }

    func testTheTriggerWorksAgainAfterTheTapWasOff() {
        XCTAssertEqual(run([.tapDisabled, .down(ours: true), .up]),
                       [false, true, true])
    }
}
