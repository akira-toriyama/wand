// Entry point. Bare `wand` runs the daemon; every other argv is one
// yabai-style `wand <domain> --<verb> [VALUE …]` command, resolved
// against `grammar` (sill CLIKit). Three kinds of verb: client verbs
// (`daemon --reload` / `--quit` / `--show`, `tome --open`) talk to the
// running daemon; standalone verbs (`config --*`, `cast --*`,
// `tome --validate`, `daemon --resign`) do not. The handler bodies live
// in `Commands+<domain>.swift` as extensions of this enum; this file owns
// the grammar table and nothing else.
//
// `@main enum WandApp` — NOT top-level `main.swift`. The enum form lets
// `@testable import WandApp` work without launching the daemon
// (WandAppTests dispatches the grammar; same trap as facet/ws-tabs —
// don't reintroduce main.swift).

import AppKit
import Foundation
import CLIKit
import WandCore

@main
enum WandApp {

    @MainActor
    static func main() {
        let argv = Array(CommandLine.arguments.dropFirst())
        // `CLIKit.finish` writes the outcome and exits — the one exit site
        // of the CLI. Bare argv falls through to the daemon.
        if let outcome = CLIKit.dispatch(argv, grammar) { CLIKit.finish(outcome) }
        runServer()
    }

    /// wand's whole command line, declared once (sill CLIKit). How argv
    /// resolves, which handler runs, `--help` (whole and per domain), every
    /// usage error and the EXIT CODES table are derived from this one
    /// table; wand keeps only the vocabulary, the summaries, what a value
    /// means (`--at`, `cast --test`'s PATTERN), and each handler. Adding a
    /// verb or a modifier means adding it here — and to WandAppTests'
    /// route table.
    static let grammar = CLIKit.Grammar(
        tool: "wand", version: version,
        summary: "global mouse-gesture daemon for macOS",
        bare: "run as agent (CGEventTap loop)",
        domains: [
            CLIKit.Domain(
                "daemon", "lifecycle (--reload / --show / --quit need a running daemon)",
                verbs: [
                    CLIKit.Verb(
                        "--reload",
                        "re-read config.toml (also on save;\n"
                            + "[cast]/[tome] button + modifiers and\n"
                            + "[tome].enabled need a restart)",
                        needsDaemon: true, run: daemonReload),
                    CLIKit.Verb(
                        "--show", "rule count, trigger, last gestures,\ncounters, last reload",
                        needsDaemon: true, run: daemonShow),
                    CLIKit.Verb(
                        "--quit", "terminate the running daemon",
                        needsDaemon: true, run: daemonQuit),
                    CLIKit.Verb(
                        "--resign",
                        "re-sign Wand.app with \"wand Local\n"
                            + "Signing\" + restart (run once after\n"
                            + "`brew install` / `brew upgrade`)",
                        run: daemonResign),
                ]),
            CLIKit.Domain(
                "cast", "stroke recognition",
                verbs: [
                    CLIKit.Verb(
                        "--test", .takes("PATTERN", optional: "APP"),
                        "dry-run: which rule PATTERN (L U R D)\n"
                            + "fires, optionally on bundle id APP",
                        run: castTest),
                    CLIKit.Verb(
                        "--record",
                        "draw gestures, print paste-ready\n"
                            + "[[cast.cursor.rule]] blocks (with no\n"
                            + "daemon running; Ctrl-C stops it)",
                        run: castRecord),
                ]),
            CLIKit.Domain(
                "tome", "menu rows",
                verbs: [
                    CLIKit.Verb(
                        "--open",
                        "pop the tome at X Y with the items\n"
                            + "file's rows (via the running daemon;\n"
                            + "for an upstream trigger)",
                        modifiers: ["--selection", "--title"], requires: ["--items", "--at"],
                        needsDaemon: true, run: tomeOpen),
                    CLIKit.Verb(
                        "--validate", "check a standalone items file",
                        requires: ["--items"], run: tomeValidate),
                ],
                modifiers: [
                    CLIKit.Modifier("--items", .takes("PATH"), "a [[tome.cursor.item]] file"),
                    CLIKit.Modifier(
                        "--at", .takes("X", "Y"), "Cocoa screen point (Y-up; negatives OK)"),
                    CLIKit.Modifier(
                        "--selection", .takes("TEXT"), "$WAND_SELECTION for shell actions"),
                    CLIKit.Modifier(
                        "--title", .takes("TEXT"),
                        "replaces the AX-fetched window title\nin $WAND_TARGET_TITLE"),
                ]),
            CLIKit.Domain(
                "config", "settings (no daemon needed)",
                verbs: [
                    CLIKit.Verb(
                        "--validate",
                        "check config.toml against the schema;\n"
                            + "print every warning (clamps, drops)",
                        run: configValidate),
                    CLIKit.Verb(
                        "--doctor",
                        "health report: Accessibility, config,\n"
                            + "daemon, event taps, tuning, rules",
                        modifiers: ["--json"], run: configDoctor),
                    CLIKit.Verb(
                        "--emit-schema",
                        "print the config.toml JSON Schema\n"
                            + "(Draft-07) generated from the parser",
                        run: configEmitSchema),
                ],
                modifiers: [
                    CLIKit.Modifier("--json", "print the report as JSON"),
                ]),
        ],
        exitCodes: [
            1: "the command failed (stderr says why): config.toml is\n"
                + "invalid, unparseable or has no [failsafe] block, a\n"
                + "--doctor check failed, an items file is unreadable or\n"
                + "yields no rows, or --resign could not sign",
            3: "also: cast --record while a daemon is running",
        ],
        footer: """
            ENVIRONMENT
              WAND_DEBUG    set (any value) to log debug lines and mirror
                            /tmp/wand.log to stderr (run.sh sets it)

            CONFIG
              ~/.config/wand/config.toml is the single source of truth;
              wand never writes to it. Editor schema:
                wand config --emit-schema > config.schema.json

            DOCS
              https://github.com/akira-toriyama/wand
            """)

    /// The marketing version (`CFBundleShortVersionString`) that package.sh
    /// and the Homebrew formula stamp into Wand.app from the release tag. A
    /// binary run outside the bundle (`.build/…/wand`) has no Info.plist, so
    /// it says it is a development build instead of a stale number — halo's
    /// and facet's `--version` read the same key the same way.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "(development build)"
    }
}
