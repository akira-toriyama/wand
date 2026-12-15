import Foundation

/// The config parser's warnings: a value clamped, a rule or tome entry
/// dropped, an enum name not recognised, a retired form, a schema violation
/// on the daemon's load path, no config file at all.
///
/// Each warning is one `log.line("config: …")` — the daemon's record of what
/// it loaded. While `collect` runs, the warnings raised inside it are also
/// handed back to its caller, which is how `config --validate` and
/// `tome --validate` print them on stderr and count them, so the user does
/// not have to tail /tmp/wand.log to see why a rule went missing.
///
/// The collector is task-local and bound only for the duration of
/// `collect`: there is no process-wide switch to set and forget, and a
/// nested `collect` keeps its warnings to itself.
public enum ConfigWarnings {

    /// Raise one warning. `message` is the text after `config: ` in the log.
    public static func warn(_ message: String) {
        log.line("config: \(message)")
        current.get()?.append(message)
    }

    /// Run `body` and return its result with every warning it raised, in
    /// the order they were raised.
    public static func collect<T>(
        _ body: () throws -> T
    ) rethrows -> (value: T, warnings: [String]) {
        let sink = Sink()
        let value = try current.withValue(sink, operation: body)
        return (value, sink.messages)
    }

    private static let current = TaskLocal<Sink?>(wrappedValue: nil)

    /// Lock-guarded: `Sendable` is what a task-local value must be, and a
    /// warning raised on another thread inside `collect` must not race the
    /// list it lands in.
    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []

        func append(_ message: String) {
            lock.lock()
            defer { lock.unlock() }
            stored.append(message)
        }

        var messages: [String] {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }
}
