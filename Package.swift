// swift-tools-version:6.0
//
// wand — macOS daemon for cursor-anchored mouse automation.
// Ships two trigger families on one daemon:
//   - cast (right-button + drag — the original `stroke` project's
//     feature; "stroke" remains the domain term for the drawn shape)
//   - tome (middle-click + non-activating NSPanel of rows)
// Both dispatch actions against the cursor-anchored window.
//
// Architecture is hexagonal (Ports & Adapters), mirroring facet's
// three-layer split. See docs/architecture.md for the diagram.
//
//   WandCore             pure logic: rule matching, TOML config.
//                        No AppKit, no AX, no CG event handling.
//                        Fully testable.
//
//   WandAdapterMacOS     real-world glue: CGEventTap mouse capture,
//                        AXUIElementCopyElementAtPosition window
//                        targeting (the heart of the cursor-anchored
//                        spine), action dispatch via AX + CGEvent.
//
//   WandAdapterTest      synthetic MouseSource for end-to-end tests
//                        of the recognition + matching pipeline
//                        without real mouse hardware.
//
//   WandApp              executable target: @main, CLI argv,
//                        Controller orchestration.
//
// Tests live under Tests/<Module>Tests. GUI is deliberately absent
// — the app is config.toml-driven (no settings window).

import PackageDescription

let package = Package(
    name: "wand",
    // macOS-26 floor, inherited from sill. sill v2.0.0 raised its own floor to
    // 26 for the SwiftUI migration, so any consumer that steps past sill 1.x
    // adopts it too — this is that step (family policy t-tbar D2 / t-fs7p).
    // Spelled as a string because `.v26` does not exist in this toolchain's
    // PackageDescription.
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "wand", targets: ["WandApp"]),
        .library(name: "WandCore", targets: ["WandCore"]),
    ],
    dependencies: [
        // sill — the shared theme foundation (atelier). WandCore takes
        // the pure `Palette` module (ThemeSpec → wand's String-token
        // CastThemePalette / TomeThemePalette bridge + EffectIntensity);
        // WandAdapterMacOS additionally takes `Effects` for the shared
        // neon flash data, `drawLinePets` and the numbers of a particle
        // burst, plus `PaletteKit` + `ThemeKitUI`: the row context menu is
        // sill's `ThemedMenu` (wand#128), fed a `ResolvedPalette` derived from
        // the same `TomeLook` as the rows, the tome is its list in its
        // window shell (`ThemeKit`), with drag values from `ListCore`, and the
        // fire effects are sill views in its `OverlayShell`. PaletteKit also reads
        // the config's color tokens (`NSColor.parseToken`). sill 0.6.0
        // moves the pure `LinePet` vocabulary into
        // `Palette` (so a no-AppKit Core can validate it) and adds
        // `drawLinePets(…chaseGap:)` — both consumed by wand's line-pets
        // dedup. WandCore also takes the `Toml` module — the family's ONE
        // TOML implementation (wand's in-tree TOML.swift folded into sill in
        // Phase 1.6, then moved out to the standalone swift-toml-edit repo at
        // sill 0.11.0). Pinned to the next-minor range like the other family
        // apps; Package.resolved locks the exact commit.
        //
        // Floor 0.9.0 = the `ConfigSchema` module — one declarative `Spec`
        // describes wand's whole config.toml surface and emits the JSON
        // Schema taplo uses for completion/validation
        // (`wand config --emit-schema`). 0.9.0 is an additive superset of
        // 0.7.x; the existing Palette / Toml / Effects usage is unaffected.
        // Floor 0.11.0 = the release that removed sill's in-tree `Toml`
        // (moved to swift-toml-edit, below). It also carries the `CLIKit`
        // module — the family's shared yabai-style argv tokenizer (Phase 3):
        // WandApp's CLI dispatch declares each domain's verb arity and CLIKit
        // consumes values (incl. negative `--at` coords) without the
        // `--verb=value` form. Palette / ConfigSchema / Effects usage is
        // unaffected.
        // Floor 5.0.0. The 1.29.0→5.x jump crosses four sill majors, but wand
        // linked `Palette` / `Effects` / `CLIKit` / `ConfigSchema` at the
        // time — not yet ThemeKitUI — and every one of those majors
        // reshaped the SwiftUI widget layer. Measured: `swift build` was
        // clean with zero source changes. What the jump DOES bring is catalog churn: sill retired
        // `catppuccin-latte` and added biolume / midas / spectre, so the
        // theme-name test and the emitted schema move with this bump.
        // Floor 6.0.0. The breaking piece wand feels is `paletteFor` going
        // FAILABLE (returns `ThemeSpec?` — the old `?? .terminal` clamp is
        // gone, t-0j0z): wand's bridge unwraps loudly on its pre-validated
        // names. v6 also brings `RetiredTheme` tombstones, so the config
        // reject hint can say "retired in v1.36.0" instead of a Levenshtein
        // guess.
        // Floor 8.8.4 is COUPLED to swift-toml-edit 3.x below: sill >= 8.1.0
        // requires toml-edit 3.x, so bumping either dependency alone fails
        // resolution — move both in one commit. Dependabot ignores
        // akira-toriyama/*, so nothing else will flag the pairing.
        // Floor 9.0.0: ThemeKit holds its icon SVGs in source, so the
        // build writes no sill_ThemeKit.bundle and Wand.app ships none.
        // Floor 9.1.0: the first tag with `FileWatch` (sill#244), which
        // replaces wand's own ConfigWatcher; `LogKit` (shipped in 8.9.0)
        // replaces wand's own `Log`.
        // Floor 10.1.0 — the CLIKit major (10.0.0, sill#246): one `Grammar`
        // table drives resolve, dispatch, help and the exit; the v9
        // tokenizer API (`parse` / `Spec` / `die`) wand called is gone.
        // Floor 10.3.0 — the first tag with `DaemonKit` (sill#249), the link
        // between the daemon and its CLI: liveness by a locked
        // /tmp/wand.lock (it replaced wand's `pgrep -f`), the DNC post,
        // the status file.
        // Floor 10.5.0 — the first tag with `Glob` and `ScreenCoords`
        // (sill#261).
        // Floor 11.1.0 — `NSColor.parseToken` (11.0.0, sill#262) replaces
        // wand's own color parser. The 11.0.0 major removed the chomp trail
        // parts and renamed the unit of a frozen frame; wand uses neither.
        // Floor 12.0.0 — ConfigSchema's `Spec` decodes rows (sill#265) and
        // reads the tree of `Toml.parse`; CLIKit lists exit 3 from
        // `needsDaemon` (sill#266).
        // Floor 13.1.0 — `LinePetsView.maxFramesPerSecond`: the pets of a cast
        // walk 110 pt/s, which is 4 pt a frame at the default of 30.
        // Floor 13.2.0 — `ParticleBurstView(seed:)`: every burst rolls its own
        // dots.
        // Floor 13.3.0 — `DaemonLink.resign`, the whole of `daemon --resign`.
        // Floor 13.3.0 — what the rows of the tome need to look as they did
        // before sill drew them: `ThemedListStyle.sizes`, `types` and
        // `usesVibrantInks`, the inks of a row, and `insertionLineInk`.
        .package(url: "https://github.com/akira-toriyama/sill.git",
                 .upToNextMinor(from: "13.3.0")),
        // swift-toml-edit — the family's ONE TOML implementation (Sill-1).
        // Provides the `Toml` module WandCore reads config with
        // (`Toml.parse`, which throws on a file that is not TOML).
        // Floor 3.0.2 — `parse` keeps a `[header]` with no key under it, so a
        // bare `[failsafe]` counts as the block (FailsafeDriftTests).
        .package(url: "https://github.com/akira-toriyama/swift-toml-edit.git",
                 .upToNextMajor(from: "3.0.2")),
    ],
    targets: [
        .target(
            name: "WandCore",
            dependencies: [
                .product(name: "Palette", package: "sill"),
                .product(name: "Toml", package: "swift-toml-edit"),
                // ConfigSchema: one declarative `Spec` describes wand's whole
                // config.toml surface and emits the JSON Schema for taplo
                // completion (`wand config --emit-schema`) — generated from
                // the same parser source, so editor schema and parser never
                // drift.
                .product(name: "ConfigSchema", package: "sill"),
                // LogKit: the family's two-level logger. WandCore owns the
                // process-wide `log` (Logging.swift) so every layer — the
                // tap thread included — logs through one handle.
                .product(name: "LogKit", package: "sill"),
                // Gesture: the stroke recognizer (samples → `LURD`
                // directions) and the `[cast.recognition]` values.
                // `WandEvent` carries its `Sample`, so every target that
                // reads samples links it too.
                .product(name: "Gesture", package: "sill"),
                // Glob: the `*` / `?` match behind `apps`, `[exclude].apps`
                // and `filter-title`.
                .product(name: "Glob", package: "sill"),
                // Motion: the easing curve of the cast's badge and banner.
                .product(name: "Motion", package: "sill"),
            ]),
        .target(
            name: "WandAdapterMacOS",
            dependencies: [
                "WandCore",
                .product(name: "Palette", package: "sill"),
                .product(name: "Effects", package: "sill"),
                .product(name: "PaletteKit", package: "sill"),
                .product(name: "ThemeKit", package: "sill"),
                .product(name: "ThemeKitUI", package: "sill"),
                // ListCore: the drag values of the tome's list. Motion: the
                // easing of the cards' exits.
                .product(name: "ListCore", package: "sill"),
                .product(name: "Motion", package: "sill"),
                .product(name: "Gesture", package: "sill"),
                // ScreenCoords: CG ↔ AppKit positions, given
                // `NSScreen.primaryHeight` (PrimaryScreen.swift).
                .product(name: "ScreenCoords", package: "sill"),
            ]),
        .target(
            name: "WandAdapterTest",
            dependencies: ["WandCore",
                           .product(name: "Gesture", package: "sill")]),
        .executableTarget(
            name: "WandApp",
            dependencies: [
                "WandCore",
                "WandAdapterMacOS",
                // CLIKit — the family's one command-line grammar. WandApp
                // declares `wand <domain> --<verb>` once (`WandApp.grammar`)
                // and CLIKit derives resolve, help, usage errors and the
                // exit from it (values taken verbatim, incl. negative --at
                // coords).
                .product(name: "CLIKit", package: "sill"),
                // ConfigSchema: shared schema engine. `config --validate`
                // surfaces ValidationError from WandConfig.validate (t-0029).
                .product(name: "ConfigSchema", package: "sill"),
                // FileWatch: the config hot-reload watcher (follows the
                // path through atomic saves, waits for a missing file,
                // trailing debounce). runServer owns it; Core stays free of
                // file-system sources.
                .product(name: "FileWatch", package: "sill"),
                // DaemonKit: the daemon's link to its CLI (`WandApp.link`).
                // runServer claims /tmp/wand.lock and the Controller
                // observes commands; a client verb checks the lock, posts,
                // reads the status file.
                .product(name: "DaemonKit", package: "sill"),
                .product(name: "Gesture", package: "sill"),
                .product(name: "ScreenCoords", package: "sill"),
                // PaletteKit: `NSColor.parseToken`, for the burst's color.
                .product(name: "PaletteKit", package: "sill"),
            ]),
        .testTarget(
            name: "WandCoreTests",
            // Palette: ThemeTests validates wand's name bridge against sill's
            // LIVE `canonicalThemeNames` rather than a copied list — see the
            // comment there. WandCore imports Palette but does not re-export
            // it, so the test target needs its own link.
            // Effects: the cast's marks are resampled with sill's walker, as
            // the overlay does it (Effects links AppKit, so WandCore cannot).
            dependencies: ["WandCore", .product(name: "Palette", package: "sill"),
                           .product(name: "Effects", package: "sill"),
                           .product(name: "Gesture", package: "sill")]),
        // Drives the synthetic MouseSource end-to-end through sill's
        // recognition and Core's matching — the real consumer of
        // WandAdapterTest that the docs describe.
        .testTarget(
            name: "WandIntegrationTests",
            dependencies: ["WandCore", "WandAdapterTest",
                           .product(name: "Gesture", package: "sill")]),
        // The cast tap and the failsafe, fed CGEvents directly: no tap is
        // installed and no Accessibility grant is needed.
        .testTarget(
            name: "WandAdapterMacOSTests",
            dependencies: ["WandAdapterMacOS", "WandCore",
                           .product(name: "Palette", package: "sill"),
                           .product(name: "Effects", package: "sill"),
                           .product(name: "ThemeKit", package: "sill"),
                           .product(name: "ThemeKitUI", package: "sill"),
                           .product(name: "ListCore", package: "sill")]),
        // The command line: `WandApp.grammar` resolved and dispatched the
        // way `main` does, minus the exit. `@testable import` of the
        // executable target is why `@main enum WandApp` is not a
        // top-level main.swift.
        .testTarget(
            name: "WandAppTests",
            dependencies: ["WandApp", "WandCore",
                           .product(name: "CLIKit", package: "sill"),
                           .product(name: "DaemonKit", package: "sill")]),
    ]
)
