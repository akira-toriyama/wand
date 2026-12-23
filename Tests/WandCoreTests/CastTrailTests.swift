import CoreGraphics
import Effects
import Gesture
import XCTest
@testable import WandCore

/// The path of a stroke, and where each trail style puts its marks on it.
final class CastTrailTests: XCTestCase {

    /// Down, then right. The hand is a few points off the axis.
    private func stroke() -> CastTrail {
        var trail = CastTrail()
        for (x, y) in [(100, 300), (101, 280), (99, 262), (98, 240),
                       (104, 239), (118, 241), (140, 238), (160, 243)] {
            trail.append(CGPoint(x: x, y: y), minStrokePx: 16)
        }
        return trail
    }

    /// The finished stroke, resampled the way the overlay does it: 60 pt down,
    /// 60 pt right.
    private func marks(every spacing: CGFloat) -> [PathMark] {
        var trail = stroke()
        trail.finish()
        return resampleAlongPolyline(trail.points(straightened: true), interval: spacing)
            .map { PathMark(point: CGPoint(x: $0.point.x, y: $0.point.y),
                            tangent: CGVector(dx: $0.tangent.x, dy: $0.tangent.y)) }
    }

    private func points(_ xy: [(CGFloat, CGFloat)]) -> [CGPoint] {
        xy.map { CGPoint(x: $0.0, y: $0.1) }
    }

    // MARK: the path

    func testATurnPutsTheFinishedSegmentOnItsAxis() {
        let line = stroke().line(straightened: true)
        XCTAssertEqual(line.turns, points([(100, 300), (100, 240)]))
        XCTAssertEqual(line.tail, points([(104, 239), (118, 241), (140, 238), (160, 243)]))
    }

    func testTheEndOfAGesturePutsTheLastSegmentOnItsAxis() {
        var trail = stroke()
        trail.finish()
        XCTAssertEqual(trail.points(straightened: true),
                       points([(100, 300), (100, 240), (160, 240)]))
        XCTAssertEqual(trail.cursor, CGPoint(x: 160, y: 240))
    }

    func testWithoutStraighteningTheTrailIsEverySample() {
        XCTAssertEqual(stroke().points(straightened: false),
                       points([(100, 300), (101, 280), (99, 262), (98, 240),
                               (104, 239), (118, 241), (140, 238), (160, 243)]))
    }

    func testAClickHasNoTrail() {
        var trail = CastTrail()
        XCTAssertFalse(trail.isVisible)
        trail.append(CGPoint(x: 5, y: 5), minStrokePx: 16)
        XCTAssertFalse(trail.isVisible)
        trail.append(CGPoint(x: 6, y: 5), minStrokePx: 16)
        XCTAssertTrue(trail.isVisible)
    }

    // MARK: the styles

    func testDashesGrowWithTheWidth() {
        XCTAssertEqual(LineTrail.dash(.normal, width: 5), [])
        XCTAssertEqual(LineTrail.dash(.dashed, width: 5), [15, 10])
        XCTAssertEqual(LineTrail.dash(.dotted, width: 5), [3, 10])
        XCTAssertEqual(LineTrail.cornerRadius(lineWidth: 3), 12)
    }

    func testPixelCellsFollowTheTrailOnce() {
        let line = PixelTrail.cells(along: marks(every: PixelTrail.spacing), width: 1)
        XCTAssertEqual(line, (stride(from: 300, through: 240, by: -5).map { (100, $0) }
                              + stride(from: 105, through: 160, by: 5).map { ($0, 240) })
            .map { CGRect(x: $0.0, y: $0.1, width: 5, height: 5) })

        let band = PixelTrail.cells(along: marks(every: PixelTrail.spacing), width: 3)
        XCTAssertEqual(band.prefix(4).map(\.origin),
                       points([(95, 300), (100, 300), (105, 300), (95, 295)]))
        // Two bands of 3 by 13 cells, which share four at the corner.
        XCTAssertEqual(band.count, 74)
        XCTAssertEqual(Set(band.map { "\($0)" }).count, 74)
    }

    func testTheRainbowRoadHasFourCellsOfEachColor() {
        XCTAssertEqual([0, 3, 4, 27, 28].map { PixelTrail.color(ofCell: $0, of: 7) },
                       [0, 0, 1, 6, 0])
    }

    func testGlyphsAreRandomButStayBetweenRedraws() {
        func slots(_ time: TimeInterval) -> [AsciiTrail.Slot] {
            AsciiTrail.slots(along: marks(every: AsciiTrail.spacing), width: 2,
                             glyphSize: CGSize(width: 8, height: 16), seed: 7, at: time)
        }
        let first = slots(1)
        XCTAssertEqual(first.prefix(2).map(\.rect),
                       [CGRect(x: 92, y: 292, width: 8, height: 16),
                        CGRect(x: 100, y: 292, width: 8, height: 16)])
        XCTAssertEqual(first.map { AsciiTrail.glyphs[$0.glyph] }.joined(),
                       "#^o**#o.#~:xo.o^~o^:x^")
        XCTAssertEqual(slots(1.12), first)
        XCTAssertEqual(slots(1.13).map { AsciiTrail.glyphs[$0.glyph] }.joined(),
                       ":x~o~o~*~::.*=~++.xo^x")
    }

    func testChevronsPointAlongTheTrail() {
        let arrow = ArrowTrail(width: 3)
        XCTAssertEqual(arrow.lineWidth, 2.4, accuracy: 1e-9)
        let marks = marks(every: arrow.spacing)
        XCTAssertEqual(marks.count, 9)
        // Down, then right.
        assertEqual(arrow.chevron(at: marks[0]), [(109, 307.2), (100, 295.2), (91, 307.2)])
        assertEqual(arrow.chevron(at: marks[8]), [(152.8, 249), (164.8, 240), (152.8, 231)])

        let thin = ArrowTrail(width: 1)
        XCTAssertEqual(thin.lineWidth, 1.5)
        XCTAssertEqual(thin.spacing, 11.2, accuracy: 1e-9)
    }

    func testPawPrintsAlternateBesideTheTrail() {
        let paws = PawTrail(width: 3)
        let prints = paws.prints(along: marks(every: paws.spacing))
        assertEqual(prints.map(\.center),
                    [(105, 300), (95, 264), (112, 245), (148, 235), (160, 245)])
        for (print, angle) in zip(prints, [-1, -1, -0.5, -0.5, -0.5]) {
            XCTAssertEqual(print.angle, angle * .pi, accuracy: 1e-9)
        }
        let large = PawTrail(width: 9)
        XCTAssertEqual([large.spacing, large.pointSize], [108, 54])
        XCTAssertEqual(large.outlinePad, 3.6, accuracy: 1e-9)
        XCTAssertEqual([paws.spacing, paws.pointSize, paws.outlinePad], [36, 18, 1.5])
    }

    func testATrailThatEndsOnItsSpacingHasOneMarkThere() {
        let paws = PawTrail(width: 2)   // 24 pt apart, on a trail of 120 pt
        XCTAssertEqual(paws.prints(along: marks(every: paws.spacing)).count, 6)
    }

    private func assertEqual(_ a: [CGPoint], _ b: [(CGFloat, CGFloat)],
                             line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (a, b) in zip(a, b) {
            XCTAssertEqual(a.x, b.0, accuracy: 1e-9, line: line)
            XCTAssertEqual(a.y, b.1, accuracy: 1e-9, line: line)
        }
    }
}
