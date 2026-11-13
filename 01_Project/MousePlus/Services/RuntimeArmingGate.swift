import Foundation

/// The slice of `RuntimeSafetyCoordinator` the arming gate depends on.
@MainActor
protocol RuntimeArmingLatch: AnyObject {
    var isLatched: Bool { get }
    func startMonitoring()
}

extension RuntimeSafetyCoordinator: RuntimeArmingLatch {}

/// Single place that decides whether anything may be armed or shown. After a trust
/// loss the coordinator latches permanently, so configuration saves, permission
/// grants and queued trigger events must all become no-ops. The effects themselves
/// are supplied by the caller; this type only decides whether they run.
@MainActor
final class RuntimeArmingGate {
    private let latch: any RuntimeArmingLatch

    init(latch: any RuntimeArmingLatch) {
        self.latch = latch
    }

    /// Routes a trigger event to `dispatch` unless latched. Includes the `.cancel`
    /// that `TriggerService.stop()` yields asynchronously during loss teardown.
    func routeTriggerEvent<Event>(_ event: Event, dispatch: (Event) -> Void) {
        guard !latch.isLatched else { return }
        dispatch(event)
    }

    /// Applies a configuration: reload the ring, (re)arm triggers, rebind the Settings
    /// hotkey, then start trust monitoring, in that order. Nothing runs when latched.
    func applyConfiguration(
        reloadRing: () -> Void,
        armTriggers: () -> Void,
        applySettingsHotkey: () -> Void
    ) {
        guard !latch.isLatched else { return }
        reloadRing()
        armTriggers()
        applySettingsHotkey()
        latch.startMonitoring()
    }

    /// Runs `show` unless latched.
    func showRing(_ show: () -> Void) {
        guard !latch.isLatched else { return }
        show()
    }

    /// Runs `rebind` unless latched.
    func rebindSettingsHotkey(_ rebind: () -> Void) {
        guard !latch.isLatched else { return }
        rebind()
    }
}
