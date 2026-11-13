import XCTest
@testable import MousePlus

/// Scripted trust sensor. No timers, no probe, no TCC access.
@MainActor
private final class GateFakeSensor: RuntimeTrustSensing {
    var trustReadIsFalse = false
    private var onLoss: (() -> Void)?
    private(set) var startCount = 0
    func start(onLoss: @escaping () -> Void) { startCount += 1; self.onLoss = onLoss }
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
        XCTAssertEqual(h.sensor.startCount, 1, "the gate starts monitoring exactly once per apply")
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
        let startsBeforeApply = h.sensor.startCount
        h.applyConfiguration()
        h.applyConfiguration()
        // Counted at the sensor: the coordinator's own latch guard would otherwise mask a gate
        // that called startMonitoring() before checking the latch.
        XCTAssertEqual(h.sensor.startCount, startsBeforeApply, "a latched apply must not restart monitoring")
        XCTAssertEqual(h.log, [])
    }

    /// Source-level tripwire for the AppDelegate wiring, which cannot be compiled headless.
    /// Every arming entry point must have exactly one call site, and that site must sit inside
    /// an `armingGate.` call (the nearest gate call above it, within the same function).
    /// Not covered: runtime behaviour of AppDelegate; this only guards against new ungated paths.
    func testAppDelegateRoutesEveryArmingEntryPointThroughTheGate() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MousePlus/MousePlusApp.swift")
        let lines = try String(contentsOf: source, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertGreaterThan(lines.count, 100, "MousePlusApp.swift not found at \(source.path)")
        for name in ["dispatchTriggerEvent", "setupTriggers", "presentRing", "bindSettingsHotkey"] {
            let callSites = lines.indices.filter { i in
                lines[i].contains("\(name)(") && !lines[i].contains("func \(name)(")
            }
            XCTAssertEqual(callSites.count, 1, "\(name) must have exactly one call site, found \(callSites.map { $0 + 1 })")
            for i in callSites {
                // Walk up to the nearest gate call; crossing a `func` boundary first means the call
                // site is not inside a gate closure.
                var j = i, gated = false
                while j >= max(0, i - 12) {
                    if lines[j].contains("armingGate.") { gated = true; break }
                    if j < i && lines[j].contains("func ") { break }
                    j -= 1
                }
                XCTAssertTrue(gated, "\(name) at MousePlusApp.swift:\(i + 1) is not inside an armingGate closure")
            }
        }
        XCTAssertFalse(lines.contains { $0.contains("isLatched") },
                       "AppDelegate must consult the gate, not read isLatched directly")
    }
}
