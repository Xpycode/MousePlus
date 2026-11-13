import XCTest
@testable import MousePlus

/// Scripted trust sensor. No timers, no probe, no TCC access.
@MainActor
private final class GateFakeSensor: RuntimeTrustSensing {
    var trustReadIsFalse = false
    private var onLoss: (() -> Void)?
    func start(onLoss: @escaping () -> Void) { self.onLoss = onLoss }
    func stop() { onLoss = nil }
    func requestProbe(reason: String) async -> Bool { true }
    func fireLoss() { onLoss?() }
}

/// A real coordinator and a real gate. Effect closures append to `log`.
@MainActor
private final class GateHarness {
    let sensor = GateFakeSensor()
    let suiteName = "RuntimeArmingGateTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    private(set) var log: [String] = []
    lazy var coordinator = RuntimeSafetyCoordinator(
        monitor: sensor,
        effects: .init(
            teardownTaps: {}, stopTriggerServices: {}, teardownRecorders: {}, closeHUD: {},
            flush: { true }, launch: { true }, terminate: {}, resumeTaps: {}
        ),
        defaults: defaults
    )
    lazy var gate = RuntimeArmingGate(latch: coordinator)

    init() { defaults = UserDefaults(suiteName: suiteName)! }

    /// Starts monitoring through the gate, then loses trust through the sensor.
    func latchThroughLoss() async {
        applyConfiguration()
        log.removeAll()
        sensor.fireLoss()
        await coordinator.lossTask?.value
    }

    func applyConfiguration() {
        gate.applyConfiguration(
            reloadRing: { log.append("reloadRing") },
            armTriggers: { log.append("armTriggers") },
            applySettingsHotkey: { log.append("settingsHotkey") }
        )
    }

    func routeTrigger() { gate.routeTriggerEvent("down") { log.append("trigger:\($0)") } }
    func showRing() { gate.showRing { log.append("showRing") } }
    func rebindHotkey() { gate.rebindSettingsHotkey { log.append("rebind") } }

    func tearDown() { defaults.removePersistentDomain(forName: suiteName) }
}

final class RuntimeArmingGateTests: XCTestCase {
    @MainActor
    func testUnlatchedEffectsFireInOrder() {
        let h = GateHarness()
        defer { h.tearDown() }
        h.applyConfiguration()
        h.routeTrigger()
        h.showRing()
        h.rebindHotkey()
        XCTAssertFalse(h.coordinator.isLatched)
        XCTAssertEqual(h.log, ["reloadRing", "armTriggers", "settingsHotkey", "trigger:down", "showRing", "rebind"])
    }

    @MainActor
    func testApplyConfigurationStartsMonitoringWhenUnlatched() {
        let h = GateHarness()
        defer { h.tearDown() }
        h.applyConfiguration()
        h.sensor.fireLoss()
        XCTAssertTrue(h.coordinator.isLatched, "monitoring was started by the gate, so loss reaches the coordinator")
    }

    @MainActor
    func testLatchedTriggerEventIsDropped() async {
        let h = GateHarness()
        defer { h.tearDown() }
        await h.latchThroughLoss()
        XCTAssertTrue(h.coordinator.isLatched)
        h.routeTrigger()
        XCTAssertEqual(h.log, [])
    }

    @MainActor
    func testLatchedConfigurationApplyAndReapplyAfterGrantFireNothing() async {
        let h = GateHarness()
        defer { h.tearDown() }
        await h.latchThroughLoss()
        h.applyConfiguration()
        // Permission granted again, configuration re-applied.
        h.applyConfiguration()
        XCTAssertEqual(h.log, [])
    }

    @MainActor
    func testLatchedShowRingFiresNothing() async {
        let h = GateHarness()
        defer { h.tearDown() }
        await h.latchThroughLoss()
        h.showRing()
        XCTAssertEqual(h.log, [])
    }

    @MainActor
    func testLatchedSettingsHotkeyRebindFiresNothing() async {
        let h = GateHarness()
        defer { h.tearDown() }
        await h.latchThroughLoss()
        h.rebindHotkey()
        XCTAssertEqual(h.log, [])
    }

    @MainActor
    func testLatchedApplyDoesNotRestartMonitoring() async {
        let h = GateHarness()
        defer { h.tearDown() }
        await h.latchThroughLoss()
        h.applyConfiguration()
        h.sensor.fireLoss()  // a restarted monitor would have re-installed the callback
        XCTAssertEqual(h.log, [])
    }
}
