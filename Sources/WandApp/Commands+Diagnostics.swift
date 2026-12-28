// Read-only one-shots: `config --validate`, `config --doctor`,
// `config --emit-schema`, `daemon --show`, `tome --validate`. None of
// them touch the event tap or post to the daemon.

import AppKit
import Foundation
import CLIKit
import DaemonKit
import WandCore
import WandAdapterMacOS

extension WandApp {

    // MARK: - config --validate

    /// `wand config --validate` — what the daemon would log about the file, on
    /// stderr, and one line on what it would run on. Exit 1 when a value in the
    /// file is not used, or the daemon would not run on it at all.
    @MainActor
    static func configValidate(_: CLIKit.Invocation) -> CLIKit.Outcome {
        validation(of: WandConfig.load())
    }

    static func validation(of loaded: LoadedConfig) -> CLIKit.Outcome {
        let count = loaded.messages.count
        guard let cfg = loaded.config, loaded.isValid else {
            return .fail(1, stderrLines(loaded.messages + ["\(count) problem(s)"]))
        }
        let tome = cfg.tome.enabled
            ? ", tome=\(cfg.tome.trigger.button.rawValue) (\(cfg.tome.items.count) item(s))"
            : ""
        let summary = "loaded \(cfg.rules.count) rule(s), "
            + "trigger=\(cfg.trigger.button.rawValue), "
            + "minStrokePx=\(cfg.recognition.minStrokePx)\(tome) — \(count) warning(s)"
        return CLIKit.Outcome(exitCode: CLIKit.ExitCode.ok,
                              stderr: stderrLines(loaded.messages + [summary]) + "\n")
    }

    static func stderrLines(_ messages: [String]) -> String {
        messages.map { "wand: \($0)" }.joined(separator: "\n")
    }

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

        let loaded = WandConfig.load()
        let path = WandConfig.path
        report.checks.append(configCheck(loaded, path: path))

        // Running (with its pid) or not is a fact; a lock file that cannot
        // be read fails the report (sill DaemonKit).
        report.checks.append(link.doctorCheck())

        let tap = MacOSMouseSource.canInstallTap()
        report.checks.append(.verdict(
            tap, "Event tap", tap ? "can install" : "cannot install (needs Accessibility)"))

        // What follows describes the config the daemon would run on.
        guard let cfg = loaded.config else { return report }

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

    /// The same decision as `config --validate`.
    static func configCheck(_ loaded: LoadedConfig, path: String) -> CLIKit.DoctorReport.Check {
        let count = loaded.messages.count
        guard let cfg = loaded.config else {
            return .verdict(false, "Config",
                            "the daemon does not run on \(path) — \(loaded.messages[0])")
        }
        guard loaded.isValid else {
            return .verdict(false, "Config",
                            "\(path) — \(count) problem(s); run `wand config --validate`")
        }
        guard FileManager.default.fileExists(atPath: path) else {
            return .info("Config",
                         "no file at \(path) — using built-in defaults (curl the template)")
        }
        return .verdict(true, "Config", "\(path) — \(cfg.rules.count) rule(s), "
            + "trigger=\(cfg.trigger.button.rawValue)"
            + (count == 0 ? "" : ", \(count) warning(s)"))
    }

    // MARK: - config --emit-schema

    /// `wand config --emit-schema` — the config.toml JSON Schema
    /// (Draft-07), generated from the same declarative `configSpec` that
    /// decodes the config, so editor schema and parser can't drift. Written
    /// byte for byte: the committed `config.schema.json` is this output.
    @MainActor
    static func configEmitSchema(_: CLIKit.Invocation) -> CLIKit.Outcome {
        CLIKit.Outcome(exitCode: CLIKit.ExitCode.ok, stdout: WandConfig.configSpec.jsonSchema())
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

    /// `wand tome --validate --items PATH` — what is wrong with an items file
    /// (what `tome --open --items` takes), then the number of its items, on
    /// stderr. Exit 1 when it gives none: `tome --open` refuses the same file.
    @MainActor
    static func tomeValidate(_ inv: CLIKit.Invocation) -> CLIKit.Outcome {
        let path = absolutePath(inv.value("--items") ?? "")
        let loaded = LoadedItems(path: path)
        guard let file = loaded.file else { return .fail(1, stderrLines(loaded.messages)) }
        let summary = "items file \(path) — \(file.items.count) item(s), "
            + "layout=\(file.layout.rawValue) — \(loaded.messages.count) warning(s)"
        return CLIKit.Outcome(exitCode: CLIKit.ExitCode.ok,
                              stderr: stderrLines(loaded.messages + [summary]) + "\n")
    }
}
