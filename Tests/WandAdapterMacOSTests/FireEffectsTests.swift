import AppKit
import Effects
import Palette
import XCTest
@testable import WandAdapterMacOS

/// The fire burst and the fire decal: what wand gives sill's views to draw,
/// and the window around them.
@MainActor
final class FireEffectsTests: XCTestCase {

    // MARK: burst

    func testEveryDotOfABurstStaysInItsWindowAndEndsWithIt() {
        for intensity in EffectIntensity.allCases {
            let half = Double(FireEffects.burstSide(intensity)) / 2
            for seed in 0..<20 {
                let burst = rollBurst(
                    seed: UInt64(seed), emission: FireEffects.burstEmission(intensity),
                    from: [(x: 0, y: 0)], colors: [0xFF0000], intensity: intensity,
                    now: 0, duration: FireEffects.burstDuration,
                    radiusSpeed: FireEffects.burstRadiusSpeed)
                for now in stride(from: 0, to: burst.duration, by: 0.03) {
                    for dot in resolveParticles(burst, now: now) {
                        XCTAssertLessThanOrEqual(abs(dot.x) + dot.radius, half)
                        XCTAssertLessThanOrEqual(abs(dot.y) + dot.radius, half)
                    }
                }
                for dot in burst.particles {
                    XCTAssertLessThanOrEqual(dot.birth + dot.life * burst.duration,
                                             burst.duration + 1e-9)
                }
            }
        }
    }

    func testABurstTakesTheHuesAroundItsColor() {
        XCTAssertEqual(FireEffects.burstColors(NSColor(HexColor(0xFC0000))),
                       [0xFC0000, 0xFC007E, 0xFC7E00, 0xFC003F, 0xFC3F00])
        XCTAssertEqual(FireEffects.burstColors(NSColor(HexColor(0x333333))),
                       Array(repeating: 0x333333, count: 5))
    }

    // MARK: decal

    func testEverySplatterStaysInItsWindow() {
        let size = 100.0, half = Double(FireEffects.decalSide(size)) / 2
        for seed in 0..<3000 {
            let splatter = rollSplatter(at: (x: 0, y: 0), size: size, colors: [],
                                        seed: UInt64(seed), now: 0)
            for unit in splatter.units {
                for (x, y) in unit.rim + unit.body + unit.droplets.joined() {
                    XCTAssertLessThanOrEqual(max(abs(x), abs(y)), half, "seed \(seed)")
                }
            }
        }
    }

    // MARK: window

    func testEachEffectHasAWindowOfItsOwnThatLeavesWithIt() {
        func windows() -> [NSWindow] {
            NSApplication.shared.windows.filter { $0.isVisible && $0.level == .screenSaver }
        }
        XCTAssertEqual(windows().count, 0)
        FireEffects.decal(at: CGPoint(x: 300, y: 200), size: 64, duration: 0.05)
        FireEffects.decal(at: CGPoint(x: 300, y: 200), size: 64, duration: 0.05)
        XCTAssertEqual(windows().map(\.frame),
                       Array(repeating: CGRect(x: 260, y: 160, width: 80, height: 80),
                             count: 2))
        XCTAssertTrue(windows().allSatisfy(\.ignoresMouseEvents))

        let deadline = Date(timeIntervalSinceNow: 5)
        while !windows().isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertEqual(windows().count, 0)
    }
}
