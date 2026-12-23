// `cast --test` / `cast --record`, plus the assist-hint formatting
// the daemon's overlay shares with them.

import AppKit
import Foundation
import CLIKit
import DaemonKit
import Gesture
import WandCore
import WandAdapterMacOS

extension WandApp {

    /// `cast --test PATTERN [APP]`: resolve which rule a pattern would
    /// fire. With a bundle id, report the single firing rule (honouring
    /// app filters + excludes); without one, list every rule that uses
    /// the pattern. Reads config; touches no event tap. A PATTERN the
    /// recogniser can never produce (outside `L U R D`, or a direction
    /// twice in a row) is a usage error, with the same reason config
    /// gives when it drops such a rule.
    @MainActor
    static func castTest(_ inv: CLIKit.Invocation) -> CLIKit.Outcome {
        let values = inv.values("--test")              // PATTERN [APP]
        let pattern = values.first ?? ""
        let bundleID = values.count > 1 ? values[1] : nil
        if let issue = Recognition.patternIssue(pattern) {
            return .fail(CLIKit.ExitCode.usage,
                         "wand: `wand cast --test` PATTERN '\(pattern)': \(issue). "
                         + "See `wand cast --help`.")
        }
        let cfg: WandConfig
        do { cfg = try WandConfig.load() } catch { return .fail(1, unparseableMessage(error)) }
        if let bid = bundleID {
            if Matcher.isExcluded(bundleID: bid, by: cfg.excludeApps) {
                return .ok("\(pattern) on \(bid) → app excluded, nothing fires")
            }
            if let rule = Matcher.match(
                pattern: pattern,
                target: Target(pid: 0, bundleID: bid, title: "",
                               frame: .zero, windowID: 0),
                rules: cfg.rules) {
                return .ok("\(pattern) on \(bid) → \"\(rule.name)\"  "
                           + "[\(actionDescription(rule.action))]")
            }
            return .ok("\(pattern) on \(bid) → no matching rule")
        }
        let matches = cfg.rules.filter { $0.pattern == pattern }
        guard !matches.isEmpty else { return .ok("no rule has pattern \"\(pattern)\"") }
        var lines = ["pattern \"\(pattern)\" is used by:"]
        for r in matches {
            lines.append("  \"\(r.name)\"  apps=\(r.apps)  [\(actionDescription(r.action))]")
        }
        return .ok(lines.joined(separator: "\n"))
    }

    private static func actionDescription(_ action: Action) -> String {
        switch action {
        case .key(let k):   return "key \(k)"
        case .ax(let v):    return "ax \(v)"
        case .shell(let c): return "shell \(c)"
        case .url(let u):   return "url \(u)"
        }
    }

    /// Render a `L U R D` pattern as arrow glyphs (`DL` → `↓←`).
    static func arrows(_ pattern: String) -> String {
        pattern.compactMap { Direction(rawValue: $0)?.arrow }.joined()
    }

    /// Build the overlay hint: the shape so far, plus a row per rule
    /// reachable from here. Each row has only the *remaining* directions
    /// (the already-drawn prefix is stripped), and `fires` marks the
    /// rule the current shape triggers now. Capped so a permissive
    /// prefix can't grow a wall.
    static func assistHint(pattern: String, candidates: [Rule]) -> CastHint {
        let rows = candidates.prefix(6).map { r in
            CastHint.Row(
                suffix: r.pattern.dropFirst(pattern.count).compactMap(Direction.init),
                name: r.name,
                icon: r.icon,
                fires: r.pattern == pattern)
        }
        return CastHint(shape: arrows(pattern), rows: Array(rows))
    }

    /// `cast --record`: interactive recorder. Installs an event tap in
    /// "recording" mode (no actions fire, every stroke including
    /// too-short ones is delivered to the print handler), refuses if the
    /// daemon is already running (would fight over the tap). Runs until
    /// Ctrl-C.
    @MainActor
    static func castRecord(_: CLIKit.Invocation) -> CLIKit.Outcome {
        let liveness: Result<DaemonLink.Liveness, DaemonLink.LockFileError>
        do throws(DaemonLink.LockFileError) {
            liveness = .success(try link.probe())
        } catch {
            liveness = .failure(error)
        }
        if let refused = recordRefusal(liveness) { return refused }

        let cfg: WandConfig
        do { cfg = try WandConfig.load() } catch { return .fail(1, unparseableMessage(error)) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        AXTarget.ensureTrusted()

        let source = MacOSMouseSource(
            trigger: cfg.trigger,
            minStrokePx: cfg.recognition.minStrokePx,
            isRecording: true
        )
        source.start { event in
            let dirs = Recognition.recognize(samples: event.samples,
                                              minStrokePx: cfg.recognition.minStrokePx)
            let (dx, dy) = event.samples.excursion
            guard !dirs.isEmpty else {
                FileHandle.standardOutput.write(Data((
                    "(too short)  samples=\(event.samples.count)  "
                    + "max|dx|=\(Int(dx)) max|dy|=\(Int(dy))  "
                    + "threshold=\(cfg.recognition.minStrokePx)  "
                    + "target=\(event.target.bundleID)\n"
                ).utf8))
                return
            }
            let pattern = dirs.patternString
            // A paste-ready rule skeleton: pattern + the exact target
            // bundle id pre-filled; the user picks an action.
            let snippet = """
            pattern=\(pattern)  samples=\(event.samples.count)  \
            max|dx|=\(Int(dx)) max|dy|=\(Int(dy))  target=\(event.target.bundleID)

            [[cast.cursor.rule]]
            name = "\(pattern)"
            pattern = "\(pattern)"
            apps = ["\(event.target.bundleID)"]
            action-type = "key"        # key | ax | shell | url
            action-keys = "cmd+w"      # ← edit me

            """
            FileHandle.standardOutput.write(Data(snippet.utf8))
        }

        FileHandle.standardError.write(Data((
            "wand cast --record: draw gestures with the configured "
            + "trigger button (\(cfg.trigger.button.rawValue) mouse, "
            + "minStrokePx=\(cfg.recognition.minStrokePx)). Ctrl-C to exit.\n"
        ).utf8))
        app.run()
        return .code(CLIKit.ExitCode.ok)
    }

    /// Why `cast --record` must not start, given what the lock says, or nil
    /// when no daemon holds it. Exit 3 is the family's daemon precondition;
    /// wand's help lists this second use of it. A lock that cannot be read
    /// refuses too: the recorder would fight a daemon it cannot see for the
    /// event tap.
    static func recordRefusal(
        _ liveness: Result<DaemonLink.Liveness, DaemonLink.LockFileError>
    ) -> CLIKit.Outcome? {
        switch liveness {
        case .success(.notRunning):
            return nil
        case let .success(.running(pid)):
            return .fail(CLIKit.ExitCode.daemonNotRunning,
                         "wand: a daemon is running\(pid.map { " (pid \($0))" } ?? "") — "
                         + "`wand daemon --quit` first, then `wand cast --record`")
        case let .failure(error):
            return .fail(CLIKit.ExitCode.daemonNotRunning,
                         "wand: cannot tell whether a daemon is running — \(error)")
        }
    }
}
