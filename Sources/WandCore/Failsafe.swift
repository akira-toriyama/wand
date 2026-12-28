/// `[failsafe]`, the mandatory block. What each key does is written in the
/// bundled `config.toml`; why the block is mandatory, in its comment there.
public struct FailsafeConfig: Sendable, Equatable {
    public var mouseHoldTimeoutSec: Int
    /// Only `"esc"` is implemented.
    public var emergencyReleaseKey: String

    public init(mouseHoldTimeoutSec: Int = 30, emergencyReleaseKey: String = "esc") {
        self.mouseHoldTimeoutSec = mouseHoldTimeoutSec
        self.emergencyReleaseKey = emergencyReleaseKey
    }
}
