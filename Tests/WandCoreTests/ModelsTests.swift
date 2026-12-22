// The canonical AX verb set the dispatcher accepts.

import XCTest
@testable import WandCore

final class ModelsTests: XCTestCase {

    func testActionAxVerbs() {
        // The single source of truth the config parser drops typos
        // against and the dispatcher's switch uses. Drift between the
        // two would silently load no-op rules.
        XCTAssertEqual(Action.axVerbs, ["close", "minimize", "zoom", "raise"])
    }
}
