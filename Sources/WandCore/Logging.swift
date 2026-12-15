import LogKit

/// The process-wide logger: `/tmp/wand.log`, switched by `WAND_DEBUG`
/// (sill LogKit's family shape — presence is the signal, there is no
/// `--debug` flag; run.sh sets it). `log.line` always reaches the file;
/// `log.debug` only while the switch is on, and with it on both levels
/// mirror to stderr, so a foreground run streams live while a brew /
/// launchd run stays quiet. A disabled `log.debug` does not build its
/// message.
///
/// A global `let`, not an injected value, because every layer logs — the
/// event tap and dispatch in the adapter as much as the config decode here
/// — and a daemon has exactly one process to log for. It lives in WandCore
/// so the Adapter and App modules reach it without crossing the layer
/// rules.
///
/// wand's one extension rides on top of it: the config warnings that
/// `config --validate` and `tome --validate` print and count
/// ([ConfigWarnings]).
public let log = Log(app: "wand")
