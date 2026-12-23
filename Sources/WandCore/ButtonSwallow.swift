// Which events of its trigger button a tap keeps from the apps.
//
// An up is the one event a user cannot do without: an app, and the
// system, hold a button as pressed until they see it. So a tap may keep
// an up only when nobody saw the down it belongs to, which is when the
// same tap kept that down. Every other up passes: the up of a click the
// trigger refused, and the one `FailsafeMonitor` posts to release a
// button that is stuck.

/// Decides, event by event, what a tap that only watches one button
/// swallows. The caller filters by button number first: an event of
/// another button must not reach this.
public struct ButtonSwallow: Sendable, Equatable {

    public enum Event: Sendable, Equatable {
        /// `ours`: the down is the trigger, its modifiers included.
        case down(ours: Bool)
        case up
        /// The system switched the tap off. Until it is on again, the
        /// button's events pass it by.
        case tapDisabled
    }

    /// The last down was swallowed and its up has not come yet.
    private var downSwallowed = false

    public init() {}

    /// Take the button's next event; true when the tap must swallow it.
    public mutating func swallows(_ event: Event) -> Bool {
        switch event {
        case .down(let ours):
            downSwallowed = ours
            return ours
        case .up:
            defer { downSwallowed = false }
            return downSwallowed
        case .tapDisabled:
            // The button may have come up and gone down again unseen.
            downSwallowed = false
            return false
        }
    }
}
