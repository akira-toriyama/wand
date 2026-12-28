import CLIKit
import DaemonKit
import Foundation
import XCTest
@testable import WandApp
@testable import WandCore

/// wand's command line through sill CLIKit: `WandApp.grammar` resolved and
/// dispatched exactly as `main` does (`CLIKit.dispatch`), minus the one exit
/// site (`CLIKit.finish`). Data in, data out — no child process, no exit.
/// The rules themselves (one verb per domain, modifier applicability,
/// duplicate flags, hints, help layout) are pinned in sill's own
/// CLIKitTests; what is pinned here is wand's table and the handlers that
/// need no daemon. Nothing here posts to a daemon or reads the user's own
/// config: a verb that needs one is dispatched only where no daemon holds
/// the lock, and refuses before it posts.
@MainActor
final class CLITests: XCTestCase {

    private func run(_ argv: [String]) -> CLIKit.Outcome? {
        CLIKit.dispatch(argv, WandApp.grammar)
    }

    // MARK: - the table

    /// Every verb of every domain, with the modifiers it may take and the
    /// ones it requires — wand's whole command line. Building the grammar
    /// also runs CLIKit's consistency check, which crashes on a
    /// contradictory table.
    func testEveryVerbAndModifierResolves() throws {
        let expected: [String: [String: (modifiers: [String], requires: [String])]] = [
            "daemon": [
                "--reload": ([], []), "--show": ([], []),
                "--quit": ([], []), "--resign": ([], []),
            ],
            "cast": ["--test": ([], []), "--record": ([], [])],
            "tome": [
                "--open": (["--selection", "--title"], ["--items", "--at"]),
                "--validate": ([], ["--items"]),
            ],
            "config": [
                "--validate": ([], []), "--doctor": (["--json"], []),
                "--emit-schema": ([], []),
            ],
        ]
        let values: [String: [String]] = [
            "--test": ["DR"], "--items": ["items.toml"], "--at": ["-100", "50"],
            "--selection": ["text"], "--title": ["title"],
        ]
        XCTAssertEqual(WandApp.grammar.domains.map(\.name), ["daemon", "cast", "tome", "config"])
        for domain in WandApp.grammar.domains {
            let verbs = try XCTUnwrap(expected[domain.name], domain.name)
            XCTAssertEqual(Set(domain.verbs.map(\.flag)), Set(verbs.keys), domain.name)
            for verb in domain.verbs {
                let want = try XCTUnwrap(verbs[verb.flag], "\(domain.name) \(verb.flag)")
                XCTAssertEqual(verb.modifiers, want.modifiers, "\(domain.name) \(verb.flag)")
                XCTAssertEqual(verb.requires, want.requires, "\(domain.name) \(verb.flag)")
                var argv = [domain.name, verb.flag] + (values[verb.flag] ?? [])
                for flag in verb.requires + verb.modifiers {
                    argv += [flag] + (values[flag] ?? [])
                }
                guard case .success(.run(let inv)) = CLIKit.resolve(argv, WandApp.grammar) else {
                    XCTFail("\(argv) did not resolve")
                    continue
                }
                XCTAssertEqual(inv.domain, domain.name)
                XCTAssertEqual(inv.verb, verb.flag)
            }
        }
    }

    /// `--at` takes its two values verbatim, negatives included — the
    /// reason wand needed arity-driven values in the first place.
    func testAtTakesNegativeCoordinatesVerbatim() {
        let resolved = CLIKit.resolve(
            ["tome", "--open", "--at", "-100", "-50.5", "--items", "m.toml"], WandApp.grammar)
        guard case .success(.run(let inv)) = resolved else {
            return XCTFail("did not resolve: \(resolved)")
        }
        XCTAssertEqual(inv.values("--at"), ["-100", "-50.5"])
        XCTAssertEqual(inv.value("--items"), "m.toml")
    }

    /// `cast --test PATTERN [APP]`: the bundle id is optional.
    func testCastTestTakesAnOptionalApp() {
        for (argv, want) in [
            (["cast", "--test", "DR"], ["DR"]),
            (["cast", "--test", "DR", "com.apple.Safari"], ["DR", "com.apple.Safari"]),
        ] {
            guard case .success(.run(let inv)) = CLIKit.resolve(argv, WandApp.grammar) else {
                XCTFail("\(argv) did not resolve")
                continue
            }
            XCTAssertEqual(inv.values("--test"), want)
        }
    }

    // MARK: - usage errors (exit 2)

    /// The two wand wordings sill's docs/clikit.md quotes, byte for byte.
    func testRequiredModifierErrors() {
        XCTAssertEqual(run(["tome", "--open", "--items", "m.toml"]),
                       CLIKit.Outcome(exitCode: 2, stderr:
                           "wand: `wand tome --open` needs --at X Y. See `wand tome --help`.\n"))
        XCTAssertEqual(run(["tome", "--open", "--items", "m.toml", "--at", "1"]),
                       CLIKit.Outcome(exitCode: 2, stderr:
                           "wand: '--at' needs 2 values (X Y), got 1. See `wand tome --help`.\n"))
    }

    /// What v9 silently dropped is an error now: `tome --validate` takes no
    /// `--at` / `--selection` / `--title`.
    func testTomeValidateRefusesTheOpenModifiers() {
        for extra in [["--at", "1", "2"], ["--selection", "s"], ["--title", "t"]] {
            let outcome = run(["tome", "--validate", "--items", "m.toml"] + extra)
            XCTAssertEqual(outcome?.exitCode, 2, "\(extra)")
            XCTAssertTrue(outcome?.stderr.hasPrefix("wand: '\(extra[0])'") ?? false,
                          outcome?.stderr ?? "nil")
        }
    }

    /// The loud-reject policy: no verb, two verbs, a flag twice, an unknown
    /// domain or flag, a flag before any domain, `--debug` — each exits 2
    /// with one `wand: …` line that points at the help.
    func testEveryMalformedArgvExitsTwo() {
        for argv in [
            ["daemon"],
            ["daemon", "--reload", "--quit"],
            ["daemon", "--reload", "--reload"],
            ["confg", "--validate"],
            ["config", "--valdate"],
            ["--validate"],
            ["--debug"],
            ["cast", "--test"],
            ["tome", "--open", "--items", "m.toml", "--at", "1", "2", "extra"],
        ] {
            let outcome = run(argv)
            XCTAssertEqual(outcome?.exitCode, 2, "\(argv)")
            XCTAssertEqual(outcome?.stdout, "", "\(argv)")
            let stderr = outcome?.stderr ?? ""
            XCTAssertTrue(stderr.hasPrefix("wand: ") && stderr.hasSuffix("--help`.\n"),
                          "\(argv): \(stderr)")
        }
        XCTAssertTrue(run(["confg", "--validate"])?.stderr.contains("did you mean 'config'") ?? false)
        XCTAssertTrue(run(["--debug"])?.stderr.hasPrefix("wand: unknown flag '--debug'") ?? false,
                      run(["--debug"])?.stderr ?? "nil")
    }

    /// What a value MEANS is wand's to check, and a bad one is a usage
    /// error too: a pattern the recogniser can never draw, a non-number
    /// screen coordinate.
    func testBadValuesExitTwo() {
        let invalid = run(["cast", "--test", "DX"])
        XCTAssertEqual(invalid?.exitCode, 2)
        XCTAssertTrue(invalid?.stderr.contains("invalid character 'X'") ?? false,
                      invalid?.stderr ?? "nil")
        XCTAssertEqual(run(["cast", "--test", "DD"])?.exitCode, 2)
        XCTAssertEqual(run(["cast", "--test", ""])?.exitCode, 2)
        for at in [["x", "1"], ["1", "nan"], ["inf", "1"]] {
            let outcome = run(["tome", "--open", "--items", "m.toml", "--at"] + at)
            XCTAssertEqual(outcome?.exitCode, 2, "\(at)")
            XCTAssertTrue(outcome?.stderr.hasPrefix("wand: --at needs two numbers") ?? false,
                          outcome?.stderr ?? "nil")
        }
    }

    // MARK: - help and version

    /// The whole help lists every verb line; `<domain> --help` and `-h` are
    /// that domain's help, exit 0 (v9: a usage error).
    func testHelpCoversEveryDomainAndVerb() throws {
        let whole = try XCTUnwrap(run(["--help"]))
        XCTAssertEqual(whole.exitCode, 0)
        XCTAssertEqual(run(["-h"]), whole)
        for domain in WandApp.grammar.domains {
            for verb in domain.verbs {
                XCTAssertTrue(whole.stdout.contains("wand \(domain.name) \(verb.flag)"),
                              "\(domain.name) \(verb.flag)")
            }
            for flag in ["--help", "-h"] {
                let help = try XCTUnwrap(run([domain.name, flag]))
                XCTAssertEqual(help.exitCode, 0)
                XCTAssertTrue(help.stdout.hasPrefix("wand \(domain.name) — "), help.stdout)
            }
        }
        XCTAssertTrue(whole.stdout.contains("WAND_DEBUG"))
        XCTAssertTrue(whole.stdout.contains("also: cast --record while a daemon is running"))
        // The verbs that exit 3 without a daemon, which is what makes help
        // list 3. wand words 3 itself, so CLIKit cannot find a missing one.
        XCTAssertTrue(whole.stdout.contains("daemon precondition"), whole.stdout)
        XCTAssertEqual(
            WandApp.grammar.domains.flatMap { domain in
                domain.verbs.filter(\.needsDaemon).map { "\(domain.name) \($0.flag)" }
            },
            ["daemon --reload", "daemon --show", "daemon --quit", "tome --open"])
    }

    func testVersion() {
        let want = CLIKit.Outcome(exitCode: 0, stdout: "wand \(WandApp.version)\n")
        XCTAssertEqual(run(["--version"]), want)
        XCTAssertEqual(run(["-V"]), want)
    }

    // MARK: - handlers that need no daemon

    /// Written byte for byte: `config.schema.json` is this output.
    func testEmitSchemaIsTheSchemaVerbatim() {
        XCTAssertEqual(run(["config", "--emit-schema"]),
                       CLIKit.Outcome(exitCode: 0, stdout: WandConfig.configSpec.jsonSchema()))
    }

    /// `config --validate` on a file of its own: it exits 0 only when wand uses
    /// every value in the file. `--doctor` decides the same.
    func testConfigValidateExitCodes() throws {
        func validate(_ text: String, _ path: String? = nil) throws -> CLIKit.Outcome {
            let path = try path ?? tomlFile(text)
            let loaded = WandConfig.load(from: path)
            let outcome = WandApp.validation(of: loaded)
            XCTAssertEqual(WandApp.configCheck(loaded, path: path).status,
                           outcome.exitCode == 0 ? .pass : .fail)
            return outcome
        }
        let good = try validate("[failsafe]\n")
        XCTAssertEqual(good.exitCode, 0, good.stderr)
        XCTAssertEqual(good.stderr, "wand: loaded 0 rule(s), trigger=right, minStrokePx=16 "
            + "— 0 warning(s)\n")

        // Set, and without effect.
        let noted = try validate("[failsafe]\n[tome.animation]\nopen = \"pop\"\n")
        XCTAssertEqual(noted.exitCode, 0, noted.stderr)
        XCTAssertTrue(noted.stderr.hasSuffix(" — 1 warning(s)\n"), noted.stderr)

        // A mistyped table: every key under it does nothing.
        let mistyped = try validate("[failsafe]\n[tomee]\nenabled = true\n")
        XCTAssertEqual(mistyped.exitCode, 1)
        XCTAssertTrue(mistyped.stderr.hasPrefix("wand: tomee ("), mistyped.stderr)
        XCTAssertTrue(mistyped.stderr.hasSuffix(":2:1): unknown table 'tomee'\nwand: 1 problem(s)\n"),
                      mistyped.stderr)

        let broken = try validate("[failsafe]\n[cast\nbutton = \"left\"\n")
        XCTAssertEqual(broken.exitCode, 1)
        XCTAssertTrue(broken.stderr.hasPrefix("wand: not valid TOML ("), broken.stderr)

        let bare = try validate("[cast]\nbutton = \"right\"\n")
        XCTAssertEqual(bare.exitCode, 1)
        XCTAssertTrue(bare.stderr.contains("has no [failsafe] block"), bare.stderr)

        // Saved as Shift_JIS: refused, not taken for a missing file.
        let path = try tomlFile("")
        try Data([0x93, 0xFA]).write(to: URL(fileURLWithPath: path))
        XCTAssertEqual(try validate("", path).exitCode, 1)
    }

    func testTomeValidate() throws {
        let good = try tomlFile("""
            [tome]
            theme = "neon"

            [[tome.cursor.item]]
            name = "Alpha"
            action-type = "shell"
            action-cmd = "echo alpha"

            [[tome.cursor.item]]
            name = "no action"
            """)
        let outcome = try XCTUnwrap(run(["tome", "--validate", "--items", good]))
        // What an items file does not use is a warning, not a refusal.
        XCTAssertEqual(outcome.exitCode, 0, outcome.stderr)
        let lines = outcome.stderr.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3, outcome.stderr)
        XCTAssertTrue(lines[0].hasSuffix(":2:1): unknown key 'theme'"), lines[0])
        XCTAssertTrue(lines[1].contains(":9:1): \"no action\" is dropped: "), lines[1])
        XCTAssertEqual(lines[2], "wand: items file \(good) — 1 item(s), layout=list — 2 warning(s)")
    }

    /// A bad items file is refused by both verbs (exit 1), and by `--open`
    /// before it looks for a daemon — so these never post anything.
    func testABadItemsFileIsRefusedBeforeTheDaemon() throws {
        let empty = try tomlFile("[[tome.cursor.item]]\nname = \"no action\"\n")
        let broken = try tomlFile("[[tome.cursor.item]\nname = \"Alpha\"\n")
        for (path, start) in [
            ("/nonexistent/items.toml", "wand: no file at /nonexistent/items.toml\n"),
            (empty, "wand: no `[[tome.cursor.item]]` row that can be used in \(empty)\n"),
            (broken, "wand: not valid TOML ("),
        ] {
            let refused = run(["tome", "--validate", "--items", path])
            XCTAssertEqual(refused?.exitCode, 1, path)
            XCTAssertTrue(refused?.stderr.hasPrefix(start) ?? false, refused?.stderr ?? "nil")
            XCTAssertEqual(run(["tome", "--open", "--items", path, "--at", "10", "-20"]), refused)
        }
    }

    // MARK: - reload

    /// `daemon --show` names what a reload cannot apply.
    func testPendingRestartNamesTheChangedBlock() {
        let startup = WandConfig.load(from: "/nonexistent/config.toml").config!
        for (change, name): ((inout WandConfig) -> Void, String?) in [
            ({ _ in }, nil),
            ({ $0.trigger.modifiers = [.cmd] }, "[cast] button/modifiers"),
            ({ $0.tome.enabled = true }, "[tome].enabled false→true"),
            ({ $0.tome.trigger.button = .side1 }, "[tome] button/modifiers"),
            ({ $0.failsafe.mouseHoldTimeoutSec = 60 }, "[failsafe]"),
            ({ $0.failsafe.emergencyReleaseKey = "f13" }, "[failsafe]"),
        ] {
            var config = startup
            change(&config)
            XCTAssertEqual(Controller.pendingRestart(from: startup, to: config),
                           name.map { [$0] } ?? [])
        }
        var off = startup
        off.overlay.enabled = false
        XCTAssertEqual(Controller.pendingRestart(from: off, to: startup),
                       ["[cast.overlay].enabled = false→true"])
        XCTAssertEqual(Controller.pendingRestart(from: startup, to: off), [])
    }

    // MARK: - the link to the daemon (sill DaemonKit)

    /// The link's strings are FROZEN wire: an older CLI posts on this name
    /// and reads this status file.
    func testTheLinkKeepsTheFrozenNames() {
        XCTAssertEqual(WandApp.link.app, "wand")
        XCTAssertEqual(WandApp.link.controlName, "com.wand.app.control")
        XCTAssertEqual(WandApp.link.statusPath, "/tmp/wand.status")
        XCTAssertEqual(WandApp.link.lockPath, "/tmp/wand.lock")
        XCTAssertEqual(ControlCommand.allCases.map(\.rawValue), ["reload", "quit", "show-menu"])
    }

    /// Every verb that needs the daemon refuses with exit 3 and the family's
    /// message when no process holds the lock — before posting anything.
    /// Skipped where a wand daemon may run (`daemon --quit` would stop it).
    func testEveryDaemonVerbRefusesWithoutADaemon() throws {
        try XCTSkipIf((try? WandApp.link.probe()) != .notRunning,
                      "a wand daemon may be running on this host")
        let items = try tomlFile("""
            [[tome.cursor.item]]
            name = "Alpha"
            action-type = "shell"
            action-cmd = "echo alpha"
            """)
        let refused = CLIKit.Outcome.fail(
            3, "wand: no daemon running — start it with `wand` (or `WAND_DEBUG=1 wand`) first")
        for argv in [["daemon", "--reload"], ["daemon", "--quit"], ["daemon", "--show"],
                     ["tome", "--open", "--items", items, "--at", "10", "-20"]] {
            XCTAssertEqual(run(argv), refused, "\(argv)")
        }
    }

    /// `cast --record` must not run beside a daemon (they would fight over
    /// the event tap), nor beside one it cannot see.
    func testCastRecordRefusesBesideADaemon() {
        XCTAssertNil(WandApp.recordRefusal(.success(.notRunning)))
        XCTAssertEqual(
            WandApp.recordRefusal(.success(.running(pid: 4954))),
            .fail(3, "wand: a daemon is running (pid 4954) — `wand daemon --quit` first, "
                     + "then `wand cast --record`"))
        XCTAssertEqual(
            WandApp.recordRefusal(.success(.running(pid: nil))),
            .fail(3, "wand: a daemon is running — `wand daemon --quit` first, "
                     + "then `wand cast --record`"))
        let unreadable = DaemonLink.LockFileError(path: "/tmp/wand.lock",
                                                  reason: "open: Permission denied")
        XCTAssertEqual(
            WandApp.recordRefusal(.failure(unreadable)),
            .fail(3, "wand: cannot tell whether a daemon is running — "
                     + "/tmp/wand.lock: open: Permission denied"))
    }

    /// `tome --open`'s arguments on the wire: the frozen userInfo keys, and
    /// the request the daemon rebuilds from what arrives.
    func testTomeOpenRequestWire() throws {
        let request = TomeOpenRequest(itemsPath: "/tmp/items.toml", x: -100, y: 50.5,
                                      selection: "text", title: nil)
        let info = request.userInfo
        XCTAssertEqual(Set(info.keys), ["items", "x", "y", "selection", "title"])
        XCTAssertEqual(info["items"] as? String, "/tmp/items.toml")
        XCTAssertEqual(info["x"] as? Double, -100)
        XCTAssertEqual(info["y"] as? Double, 50.5)
        XCTAssertEqual(info["selection"] as? String, "text")
        XCTAssertEqual(info["title"] as? String, "")

        // What the daemon receives: strings and numbers apart; "" is absent.
        let received = DaemonLink.Message(
            command: ControlCommand.showMenu.rawValue,
            strings: ["items": "/tmp/items.toml", "selection": "text", "title": ""],
            numbers: ["x": -100, "y": 50.5])
        XCTAssertEqual(TomeOpenRequest(received), request)

        for missing in ["items", "x", "y"] {
            var strings = received.strings
            var numbers = received.numbers
            strings[missing] = nil
            numbers[missing] = nil
            XCTAssertNil(TomeOpenRequest(DaemonLink.Message(
                command: received.command, strings: strings, numbers: numbers)), missing)
        }
    }

    private func tomlFile(_ text: String) throws -> String {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("wand-cli-\(UUID().uuidString).toml")
        try text.write(to: url, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.path
    }
}
