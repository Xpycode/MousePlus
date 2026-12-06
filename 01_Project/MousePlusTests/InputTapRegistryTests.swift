import XCTest
@testable import MousePlus

/// Fake tap handle: never creates a CGEventTap or mach port.
@MainActor
final class FakeTapHandle: InputTapHandle {
    private(set) var isEnabled = false
    private(set) var isInvalidated = false
    private(set) var invalidateCount = 0

    func setEnabled(_ enabled: Bool) {
        guard !isInvalidated else { return }
        isEnabled = enabled
    }

    func invalidate() {
        invalidateCount += 1
        isInvalidated = true
        isEnabled = false
    }
}

/// Records invalidate/disable calls into a shared log to prove ordering.
@MainActor
final class OrderRecordingTapHandle: InputTapHandle {
    let name: String
    let log: OrderLog
    private(set) var isEnabled = true
    init(_ name: String, log: OrderLog) { self.name = name; self.log = log }
    func setEnabled(_ enabled: Bool) {
        if !enabled { log.events.append("disable:\(name)") }
        isEnabled = enabled
    }
    func invalidate() {
        log.events.append("invalidate:\(name)")
        isEnabled = false
    }
}

@MainActor
final class OrderLog { var events: [String] = [] }

final class InputTapRegistryTests: XCTestCase {
    @MainActor
    /// S1: teardown issues no disable IPC at all, only one invalidation per handle, so a blocked
    /// WindowServer call cannot leave a later handle live.
    func testTeardownAllInvalidatesEveryHandleWithNoDisableIPC() {
        let registry = InputTapRegistry()
        let log = OrderLog()
        let handles = ["a", "b", "c"].map { OrderRecordingTapHandle($0, log: log) }
        for h in handles { registry.register(h) }

        registry.teardownAll()

        XCTAssertEqual(log.events.sorted(), ["invalidate:a", "invalidate:b", "invalidate:c"])
        XCTAssertTrue(log.events.allSatisfy { $0.hasPrefix("invalidate:") }, "no disable call: \(log.events)")
        XCTAssertEqual(registry.enabledCount, 0)
    }

    @MainActor
    func testRegisterAfterSealInvalidatesWithoutDisableIPC() {
        let registry = InputTapRegistry()
        let log = OrderLog()
        registry.seal()
        registry.register(OrderRecordingTapHandle("x", log: log))
        XCTAssertEqual(log.events, ["invalidate:x"])
        XCTAssertEqual(registry.registeredCount, 0)
    }

    @MainActor
    func testRegisterUnregister() {
        let registry = InputTapRegistry()
        let a = FakeTapHandle(), b = FakeTapHandle()
        registry.register(a)
        registry.register(b)
        registry.register(a)
        XCTAssertEqual(registry.registeredCount, 2)
        registry.unregister(a)
        XCTAssertEqual(registry.registeredCount, 1)
    }

    @MainActor
    func testTeardownAllDisablesAndInvalidatesEveryHandleAndIsIdempotent() {
        let registry = InputTapRegistry()
        let handles = (0..<3).map { _ in FakeTapHandle() }
        for h in handles { registry.register(h); h.setEnabled(true) }
        XCTAssertEqual(registry.enabledCount, 3)

        registry.teardownAll()
        XCTAssertEqual(registry.registeredCount, 0)
        XCTAssertEqual(registry.enabledCount, 0)
        XCTAssertTrue(handles.allSatisfy { $0.isInvalidated && !$0.isEnabled })

        registry.teardownAll()
        XCTAssertTrue(handles.allSatisfy { $0.invalidateCount == 1 })
    }

    @MainActor
    func testMouseTriggerTapRegistersAndUnregisters() throws {
        let registry = InputTapRegistry()
        let handle = FakeTapHandle()
        let tap = SystemMouseButtonTriggerTap(registry: registry, factory: { _, _, _ in handle })
        try tap.start { _, _ in false }
        XCTAssertEqual(registry.registeredCount, 1)
        XCTAssertTrue(handle.isEnabled)

        registry.teardownAll()
        XCTAssertEqual(registry.enabledCount, 0)
        XCTAssertTrue(handle.isInvalidated)
        tap.stop()
        XCTAssertEqual(registry.registeredCount, 0)

        try tap.start { _, _ in false }
        tap.stop()
        XCTAssertEqual(registry.registeredCount, 0)
    }

    @MainActor
    func testMouseTriggerTapCreationFailureRegistersNothing() {
        let registry = InputTapRegistry()
        let tap = SystemMouseButtonTriggerTap(registry: registry, factory: { _, _, _ in nil })
        XCTAssertThrowsError(try tap.start { _, _ in false })
        XCTAssertEqual(registry.registeredCount, 0)
    }

    @MainActor
    func testReenableAfterDisableOnlyHappensOnExplicitCall() throws {
        let registry = InputTapRegistry()
        let handle = FakeTapHandle()
        let tap = SystemMouseButtonTriggerTap(registry: registry, factory: { _, _, _ in handle })
        try tap.start { _, _ in false }
        handle.setEnabled(false) // what macOS does on a disable event
        XCTAssertFalse(handle.isEnabled)
        tap.reenable()
        XCTAssertTrue(handle.isEnabled)
        tap.stop()
    }

    @MainActor
    func testSealedRegistryRefusesBothOptionsWithoutCallingCreator() {
        for options in [CGEventTapOptions.defaultTap, .listenOnly] {
            let registry = InputTapRegistry()
            registry.seal()
            var creatorCalls = 0
            let port = SystemEventTapHandle.gatedPortCreation(options: options, registry: registry) { _ in
                creatorCalls += 1
                return nil
            }
            XCTAssertNil(port)
            XCTAssertEqual(creatorCalls, 0, "creator must not run when sealed (options \(options.rawValue))")
        }
    }

    @MainActor
    func testUnsealedRegistryPassesRequestedOptionsToCreator() {
        for options in [CGEventTapOptions.defaultTap, .listenOnly] {
            let registry = InputTapRegistry()
            var received: [CGEventTapOptions] = []
            _ = SystemEventTapHandle.gatedPortCreation(options: options, registry: registry) { opts in
                received.append(opts)
                return nil
            }
            XCTAssertEqual(received, [options])
        }
    }

    func testDisableReasonMapping() {
        XCTAssertEqual(InputTapDisableReason(eventType: .tapDisabledByTimeout), .timeout)
        XCTAssertEqual(InputTapDisableReason(eventType: .tapDisabledByUserInput), .userInput)
        XCTAssertNil(InputTapDisableReason(eventType: .otherMouseDown))
    }
}
