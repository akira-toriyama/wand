import Palette
import XCTest
@testable import WandCore

final class CardContrastTests: XCTestCase {

    private let black = HexColor(0x000000), white = HexColor(0xFFFFFF)

    func testAReadableColorIsKept() {
        // dracula's foreground on its firing card, with and without the blur.
        let text = HexColor(0xF8F8F2)
        XCTAssertNil(CardContrast.replacement(
            for: text, onFill: HexColor(0xBD93F9, 0.5), over: CardContrast.blurOverBlack))
        XCTAssertNil(CardContrast.replacement(
            for: text, onFill: HexColor(0xBD93F9, 0.78), over: black))
    }

    func testAnUnreadableColorBecomesBlackOrWhite() {
        // chomp writes yellow on yellow, github-light dark gray on blue.
        XCTAssertEqual(CardContrast.replacement(
            for: HexColor(0xFFEA00), onFill: HexColor(0xFFEA00, 0.78), over: black), black)
        XCTAssertEqual(CardContrast.replacement(
            for: HexColor(0x1F2328), onFill: HexColor(0x0969DA, 0.78), over: black), white)
    }

    /// What is behind the card, and how much of it shows, decide the ground.
    func testTheAlphasCount() {
        XCTAssertEqual(CardContrast.ratio(of: white, onFill: HexColor(0xFFFFFF, 0), over: black),
                       21, accuracy: 0.01)
        XCTAssertEqual(CardContrast.ratio(of: HexColor(0xFFFFFF, 0), onFill: white, over: black),
                       1, accuracy: 0.01)
        XCTAssertEqual(CardContrast.replacement(
            for: HexColor(0xFFFFFF, 0.85), onFill: white, over: black), black)
    }
}
