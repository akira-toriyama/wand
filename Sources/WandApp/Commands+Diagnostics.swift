// Read-only one-shots: `config --validate`, `config --doctor`,
// `config --emit-schema`, `daemon --show`, `tome --validate`. None of
// them touch the event tap or post to the daemon.

import AppKit
import Foundation
import CLIKit
import DaemonKit
import ConfigSchema
import WandCore
import WandAdapterMacOS

extension WandApp {

    // MARK: - config --validate (and the decision --doctor shares)

    /// What `config --validate` decides about a config file.
    /// `config --doctor`'s Config check is the same decision, so the two
    /// can never disagree.
    enum ConfigCheck {
        enum Problem {
            /// TOML, but against the schema: a bad type / enum / range, a
            /// name nothing declares (`WandConfig.validate`, the strict
            /// counterpart of the load).
            case schema([ValidationError])
            /// No `[failsafe]` block: the daemon refuses to start.
            case noFailsafe
        }

        /// Not TOML at all, so there is no config to look at.
        case unparseable(any Error)
        /// The config as the daemon would load it (clamped, typos dropped),
        /// the parser's warnings while loading it, and why the file fails
        /// validation; nil when it passes.
        case loaded(WandConfig, warnings: [String], problem: Problem?)
    }

    static func checkConfig(at path: String = WandConfig.path) -> ConfigCheck {
        let source = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        do {
            let errors = try WandConfig.validate(source)
            let (config, warnings) = try ConfigWarnings.collect {
                try WandConfig.load(from: path)
            }
            let problem: ConfigCheck.Problem? = !errors.isEmpty ? .schema(errors)
                : config.failsafeBlockPresent ? nil : .noFailsafe
            return .loaded(config, warnings: warnings, problem: problem)
        } catch {
            return .unparseable(error)
        }
    }

    /// `wand config --validate` — the strict schema check first (exit 1 on
    /// unparseable TOML or any violation, listing each), then the lenient
    /// load with every parser warning (clamp / drop / collision / typo)
    /// printed on stderr, so a happy rule count cannot hide a half-dropped
    /// config, and the mandatory `[failsafe]` block. Everything goes to
    /// stderr; warnings also go to /tmp/wand.log.
    @MainActor
    static func configValidate(_: CLIKit.Invocation) -> CLIKit.Outcome {
        outcome(of: checkConfig())
    }

    static func outcome(of check: ConfigCheck) -> CLIKit.Outcome {
        var lines: [String]
        switch check {
        case .unparseable(let error):
            return .fail(1, unparseableMessage(error))
        case .loaded(_, _, .schema(let errors)):
            lines = errors.map { "wand: \($0.message)" }
            lines.append("wand: \(errors.count) validation error(s)")
            return .fail(1, lines.joined(separator: "\n"))
        case .loaded(_, let warnings, .noFailsafe):
            lines = warnings.map { "wand: \($0)" }
            lines.append(failsafeMissingMessage)
            return .fail(1, lines.joined(separator: "\n"))
        case .loaded(let cfg, let warnings, nil):
            lines = warnings.map { "wand: \($0)" }
            let tomeLine = cfg.tome.enabled
                ? ", tome=\(cfg.tome.trigger.button.rawValue) "
                  + "(\(cfg.tome.items.count) item(s))"
                : ""
            let summary: String = "wand: loaded \(cfg.rules.count) rule(s), "
                + "trigger=\(cfg.trigger.button.rawValue), "
                + "minStrokePx=\(cfg.recognition.minStrokePx)\(tomeLine)"
                + " — \(warnings.count) warning(s)"
            lines.append(summary)
            return CLIKit.Outcome(exitCode: CLIKit.ExitCode.ok,
                                  stderr: lines.joined(separator: "\n") + "\n")
        }
    }

    /// Why wand does not use a config.toml that is not TOML — the same words
    /// from every verb that reads it, and from the daemon.
    static func unparseableMessage(_ error: any Error) -> String {
        "wand: config.toml: not parseable — \(error)"
    }

    /// Why wand refuses a config with no `[failsafe]` block — written once
    /// for `config --validate` and the daemon's start. See CLAUDE.md
    /// "Safety invariants" for the WHY of the mandatory-block rule.
    static let failsafeMissingMessage = """
        wand: FATAL: config.toml is missing the required [failsafe] block. \
        wand refuses to start without it (low-level mouse interception needs \
        the safety net configured explicitly). Copy the [failsafe] block from \
        the bundled template:
          https://raw.githubusercontent.com/akira-toriyama/wand/main/config.toml
        """

    // MARK: - config --doctor

    @MainActor
    static func configDoctor(_ inv: CLIKit.Invocation) -> CLIKit.Outcome {
        doctorReport().outcome(json: inv.has("--json"))
    }

    /// Health report: Accessibility, config, daemon, event taps, then the
    /// tuned values and rule patterns the daemon would apply. Fails (exit
    /// 1) when Accessibility is missing, a tap cannot be installed, or
    /// `config --validate` would fail; the daemon, tuning and rules are
    /// facts for the reader.
    @MainActor
    static func doctorReport() -> CLIKit.DoctorReport {
        var report = CLIKit.DoctorReport("wand doctor")

        let ax = AXTarget.isTrusted()
        report.checks.append(.verdict(
            ax, "Accessibility",
            ax ? "granted"
               : "NOT granted — open Wand.app and grant it in "
                 + "System Settings → Privacy & Security → Accessibility"))

        let check = checkConfig()
        let path = WandConfig.path
        switch check {
        case .loaded(_, _, nil) where !FileManager.default.fileExists(atPath: path):
            report.checks.append(.info(
                "Config", "no file at \(path) — using built-in defaults (curl the template)"))
        case .loaded(let cfg, let warnings, nil):
            let warned = warnings.isEmpty ? "" : ", \(warnings.count) warning(s)"
            let loaded: String = "\(path) — \(cfg.rules.count) rule(s), "
                + "trigger=\(cfg.trigger.button.rawValue)\(warned)"
            report.checks.append(.verdict(true, "Config", loaded))
        case .unparseable:
            report.checks.append(.verdict(
                false, "Config",
                "\(path) is not parseable TOML, and the daemon refuses to start on it — "
                    + "run `wand config --validate`"))
        case .loaded(_, _, .schema(let errors)):
            report.checks.append(.verdict(
                false, "Config",
                "\(path) — \(errors.count) schema violation(s); run `wand config --validate`"))
        case .loaded(_, _, .noFailsafe):
            report.checks.append(.verdict(
                false, "Config",
                "\(path) has no [failsafe] block — the daemon refuses to start"))
        }

        // Running (with its pid) or not is a fact; a lock file that cannot
        // be read fails the report (sill DaemonKit).
        report.checks.append(link.doctorCheck())

        let tap = MacOSMouseSource.canInstallTap()
        report.checks.append(.verdict(
            tap, "Event tap", tap ? "can install" : "cannot install (needs Accessibility)"))

        // What follows describes the loaded config; a file that is not TOML
        // gives none.
        guard case .loaded(let cfg, _, _) = check else { return report }

        // Tome diagnostics — only meaningful when opted in.
        if cfg.tome.enabled {
            let tomeTap = MacOSTomeSource.canInstallTap(trigger: cfg.tome.trigger)
            let installable: String = "can install (button=\(cfg.tome.trigger.button.rawValue), "
                + "\(cfg.tome.items.count) item(s))"
            report.checks.append(.verdict(
                tomeTap, "Tome tap", tomeTap ? installable : "cannot install"))
        } else {
            report.checks.append(.info("Tome", "disabled (`[tome].enabled = false`)"))
        }

        // Tuned values — the same ones the daemon would apply. Lets a
        // remote diagnosis confirm what's in effect without parsing
        // config.toml independently.
        let rec = cfg.recognition
        let tuning: String = "min-stroke-px=\(rec.minStrokePx) "
            + "max-segment-ms=\(rec.maxSegmentMs) "
            + "cancel-reversals=\(rec.cancelReversals) "
            + "cancel-window-ms=\(rec.cancelWindowMs)"
        report.checks.append(.info("Tuning", tuning))

        // Rule patterns — confirms the user's edits parsed where they
        // expect. Truncate at 12 to keep --doctor scannable.
        if !cfg.rules.isEmpty {
            let maxShown = 12
            var rows = cfg.rules.prefix(maxShown).map { r in
                r.pattern.padding(toLength: 6, withPad: " ", startingAt: 0)
                    + "\(r.name)  [\(r.apps.joined(separator: ","))]"
            }
            if cfg.rules.count > maxShown {
                rows.append("… +\(cfg.rules.count - maxShown) more")
            }
            report.checks.append(.info("Rules", rows.joined(separator: "\n")))
        }
        return report
    }

    // MARK: - config --emit-schema

    /// `wand config --emit-schema` — the config.toml JSON Schema
    /// (Draft-07), generated from the same declarative `configSpec` that
    /// decodes the config, so editor schema and parser can't drift. Written
    /// byte for byte: the committed `config.schema.json` is this output.
    @MainActor
    static func configEmitSchema(_: CLIKit.Invocation) -> CLIKit.Outcome {
        CLIKit.Outcome(exitCode: CLIKit.ExitCode.ok, stdout: WandConfig.jsonSchema)
    }

    // MARK: - daemon --show

    /// `wand daemon --show` — print the running daemon's status (rule
    /// count, trigger, last gesture …) from the status file it maintains,
    /// read only while a daemon holds the lock: the file outlives the
    /// daemon. Exit 3 if no daemon is running.
    @MainActor
    static func daemonShow(_: CLIKit.Invocation) -> CLIKit.Outcome {
        link.showStatus()
    }

    // MARK: - tome --validate

    /// `wand tome --validate --items PATH` — validate a standalone items
    /// file (the same shape `tome --open --items` consumes): every parser
    /// warning, then the row count, on stderr. Exit 1 when the file cannot
    /// be read, is not TOML or yields no row — the file `tome --open` would
    /// refuse.
    @MainActor
    static func tomeValidate(_ inv: CLIKit.Invocation) -> CLIKit.Outcome {
        let path = inv.value("--items") ?? ""
        guard let text = try? String(contentsOfFile: absolutePath(path), encoding: .utf8) else {
            return .fail(1, "wand: tome --validate: could not read items file \(path)")
        }
        let parsed: TomeItemsFile, warnings: [String]
        do {
            (parsed, warnings) = try ConfigWarnings.collect { try WandConfig.parseItems(text) }
        } catch {
            return .fail(1, unparseableItemsMessage(verb: "--validate", path: path, error))
        }
        guard !parsed.items.isEmpty else {
            return .fail(1, noItemsMessage(verb: "--validate", path: path, warnings: warnings))
        }
        let lines = warnings.map { "wand: \($0)" } + [
            "wand: items file \(path) — \(parsed.items.count) item(s), "
            + "layout=\(parsed.layout.rawValue) — \(warnings.count) warning(s)",
        ]
        return CLIKit.Outcome(exitCode: CLIKit.ExitCode.ok,
                              stderr: lines.joined(separator: "\n") + "\n")
    }
}
