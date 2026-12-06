import AppKit
import XCTest
@testable import MousePlus

final class TriggerServiceTests: XCTestCase {
    private let key = TriggerBinding.keyboard(keyCode: 96, modifiers: NSEvent.ModifierFlags.option.rawValue, mode: .holdRelease)
    private let button = TriggerBinding.mouseButton(buttonNumber: 4, mode: .holdRelease)

    @MainActor
    private func make() -> (TriggerService, SvcKeyboardMonitor, SvcKeyboardMonitor, SvcMouseMonitor) {
        let ctx = SvcKeyboardMonitor(), glob = SvcKeyboardMonitor(), mouse = SvcMouseMonitor()
        let service = TriggerService(
            contextualKeyboardMonitor: ctx, globalKeyboardMonitor: glob, mouseButtonMonitor: mouse
        )
        return (service, ctx, glob, mouse)
    }

    private func config(keyboard: TriggerBinding = .none, mouse: TriggerBinding = .none) -> TriggersConfig {
        var c = TriggersConfig.default
        c.keyboard = keyboard
        c.mouseButton = mouse
        c.globalHUDShortcut = .none
        return c
    }

    @MainActor
    private func makeWithTrackpad() -> (TriggerService, SvcKeyboardMonitor, SvcKeyboardMonitor, SvcMouseMonitor, SvcTrackpadMonitor) {
        let ctx = SvcKeyboardMonitor(), glob = SvcKeyboardMonitor(), mouse = SvcMouseMonitor()
        let pad = SvcTrackpadMonitor()
        let service = TriggerService(
            contextualKeyboardMonitor: ctx, globalKeyboardMonitor: glob,
            mouseButtonMonitor: mouse, trackpadTapMonitor: pad
        )
        return (service, ctx, glob, mouse, pad)
    }

    private func padConfig(tap: Bool, keyboard: TriggerBinding = .none) -> TriggersConfig {
        var c = config(keyboard: keyboard)
        c.trackpadThreeFingerTap = tap
        return c
    }

    private let padSource = TriggerSource(route: .contextual, physicalSource: .trackpadThreeFingerTap)

    @MainActor
    func testTrackpadFlagOffNeverStartsMonitor() {
        let (service, _, _, _, pad) = makeWithTrackpad()
        service.start(config: padConfig(tap: false))
        XCTAssertEqual(pad.startCount, 0)
        XCTAssertEqual(service.trackpadListenerState, .off)
    }

    @MainActor
    func testTrackpadFlagOnStartsMonitorOnce() {
        let (service, _, _, _, pad) = makeWithTrackpad()
        service.start(config: padConfig(tap: true))
        XCTAssertEqual(pad.startCount, 1)
        XCTAssertEqual(service.trackpadListenerState, .running)
    }

    @MainActor
    func testTogglingTrackpadFlagTouchesOnlyTrackpadMonitor() {
        let (service, ctx, glob, mouse, pad) = makeWithTrackpad()
        service.start(config: padConfig(tap: false))
        let before = [ctx.startCount, glob.startCount, mouse.startCount, ctx.stopCount, glob.stopCount, mouse.stopCount]
        service.updateConfig(padConfig(tap: true))
        XCTAssertEqual(pad.startCount, 1)
        service.updateConfig(padConfig(tap: false))
        XCTAssertEqual(pad.startCount, 1)
        XCTAssertEqual(pad.stopCount, 3) // start()'s teardown + one per toggle
        XCTAssertEqual(
            [ctx.startCount, glob.startCount, mouse.startCount, ctx.stopCount, glob.stopCount, mouse.stopCount], before
        )
    }

    @MainActor
    func testOtherBindingChangesDoNotRestartTrackpadMonitor() {
        let (service, _, _, _, pad) = makeWithTrackpad()
        service.start(config: padConfig(tap: true))
        service.updateConfig(padConfig(tap: true, keyboard: key))
        XCTAssertEqual(pad.startCount, 1)
        XCTAssertEqual(pad.stopCount, 1)
    }

    @MainActor
    func testTrackpadStopResumeAndStoppedServiceStaysStopped() {
        let (service, _, _, _, pad) = makeWithTrackpad()
        service.resume()
        XCTAssertEqual(pad.resumeCount, 0)
        service.start(config: padConfig(tap: true))
        service.resume()
        XCTAssertEqual(pad.resumeCount, 1)
        service.stop()
        XCTAssertEqual(service.trackpadListenerState, .off)
        let stops = pad.stopCount
        service.updateConfig(padConfig(tap: false))
        service.updateConfig(padConfig(tap: true))
        XCTAssertEqual(pad.startCount, 1)
        XCTAssertEqual(pad.stopCount, stops)
    }

    @MainActor
    func testTrackpadTapYieldsSingleDownAndNoUp() async {
        let (service, ctx, _, _, pad) = makeWithTrackpad()
        service.start(config: padConfig(tap: true, keyboard: key))
        var it = service.events.makeAsyncIterator()
        pad.sendTap(at: CGPoint(x: 12, y: 34))
        ctx.sendDown()
        guard case let .down(source, mode, point)? = await it.next() else { return XCTFail() }
        XCTAssertEqual(source, padSource)
        XCTAssertEqual(mode, .tapToggle)
        XCTAssertEqual(point, CGPoint(x: 12, y: 34))
        // The sentinel proves no .up/.cancel followed the tap.
        guard case let .down(next, _, _)? = await it.next() else { return XCTFail("unexpected event after tap") }
        XCTAssertNotEqual(next, padSource)
    }

    @MainActor
    func testLateTapAfterStopYieldsNothing() async {
        let (service, _, _, mouse, pad) = makeWithTrackpad()
        var c = padConfig(tap: true)
        c.mouseButton = button
        service.start(config: c)
        var it = service.events.makeAsyncIterator()
        let late = pad.capturedOnTap
        service.stop()
        XCTAssertNil(pad.capturedOnTap)
        late?(CGPoint(x: 1, y: 1)) // bypasses the fake's clearing; the service must ignore it
        service.start(config: c)
        mouse.sendDown(at: .zero)
        guard case let .down(source, _, _)? = await it.next() else { return XCTFail() }
        XCTAssertNotEqual(source, padSource)
    }

    @MainActor
    func testTrackpadDisableReportsOnlyTrackpadCallback() {
        let (service, _, _, _, pad) = makeWithTrackpad()
        var padReasons: [InputTapDisableReason] = []
        var generic = 0
        service.onTrackpadDisabled = { padReasons.append($0) }
        service.onDisabled = { _ in generic += 1 }
        service.start(config: padConfig(tap: true))
        pad.fireDisabled(.timeout)
        XCTAssertEqual(padReasons, [.timeout])
        XCTAssertEqual(generic, 0)
        XCTAssertEqual(pad.resumeCount, 0)
        XCTAssertEqual(service.trackpadListenerState, .running)
    }

    @MainActor
    func testTrackpadInstallFailureReportsOnlyTrackpadCallbackAndFinalState() {
        let (service, _, _, _, pad) = makeWithTrackpad()
        pad.failInstallOnStart = true
        var padFailures = 0, generic = 0
        var states: [TrackpadListenerState] = []
        service.onTrackpadInstallFailed = { padFailures += 1 }
        service.onInstallFailed = { generic += 1 }
        service.onTrackpadListenerStateChange = { states.append($0) }
        service.start(config: padConfig(tap: true))
        XCTAssertEqual(padFailures, 1)
        XCTAssertEqual(generic, 0)
        XCTAssertEqual(service.trackpadListenerState, .couldNotStart)
        XCTAssertEqual(states, [.couldNotStart])
        XCTAssertEqual(pad.startCount, 1) // no retry
    }

    @MainActor
    func testTrackpadListenerStateTransitionsReportOnlyChanges() {
        let (service, _, _, _, pad) = makeWithTrackpad()
        var states: [TrackpadListenerState] = []
        service.onTrackpadListenerStateChange = { states.append($0) }
        service.start(config: padConfig(tap: false))
        XCTAssertEqual(states, [])
        service.updateConfig(padConfig(tap: true))
        XCTAssertEqual(states, [.running])
        service.start(config: padConfig(tap: true)) // restart, same final state
        XCTAssertEqual(states, [.running])
        pad.fireDisabled(.timeout)
        XCTAssertEqual(states, [.running])
        service.updateConfig(padConfig(tap: false))
        XCTAssertEqual(states, [.running, .off])
        service.updateConfig(padConfig(tap: true))
        service.stop()
        service.stop()
        XCTAssertEqual(states, [.running, .off, .running, .off])
    }

    private func isCancel(_ e: TriggerEvent?) -> TriggerSource? {
        if case let .cancel(source)? = e { return source }
        return nil
    }

    @MainActor
    func testDisableCancelsHeldSourceReportsReasonAndDoesNotResume() async {
        let (service, ctx, _, mouse) = make()
        var reasons: [InputTapDisableReason] = []
        service.onDisabled = { reasons.append($0) }
        service.start(config: config(keyboard: key, mouse: button))
        var it = service.events.makeAsyncIterator()

        mouse.sendDown(at: .zero)
        guard case let .down(mouseSource, _, _)? = await it.next() else { return XCTFail() }
        ctx.sendDown()
        guard case let .down(keySource, _, _)? = await it.next() else { return XCTFail() }

        mouse.fireDisabled(.timeout)
        let next1 = await it.next()
        XCTAssertEqual(isCancel(next1), mouseSource)
        ctx.fireDisabled(.userInput)
        let next2 = await it.next()
        XCTAssertEqual(isCancel(next2), keySource)
        XCTAssertEqual(reasons, [.timeout, .userInput])
        XCTAssertEqual(mouse.resumeCount + ctx.resumeCount, 0)

        // Cleared: a second disable yields nothing more; next event is the sentinel down.
        mouse.fireDisabled(.timeout)
        mouse.sendDown(at: .zero)
        guard case .down? = await it.next() else { return XCTFail("unexpected cancel after cleared source") }
    }

    @MainActor
    func testInstallFailureIsForwarded() {
        let (service, _, _, mouse) = make()
        var failures = 0
        service.onInstallFailed = { failures += 1 }
        service.start(config: config(mouse: button))
        mouse.fireInstallFailed()
        XCTAssertEqual(failures, 1)
    }

    @MainActor
    func testResumeForwardsToMonitorsOnlyWhileRunning() {
        let (service, ctx, glob, mouse) = make()
        service.resume()
        XCTAssertEqual(ctx.resumeCount + glob.resumeCount + mouse.resumeCount, 0)
        service.start(config: config(keyboard: key, mouse: button))
        service.resume()
        XCTAssertEqual([ctx.resumeCount, glob.resumeCount, mouse.resumeCount], [1, 1, 1])
    }

    @MainActor
    func testStopClearsActiveSourcesAndCancelsHeldInvocation() async {
        let (service, _, _, mouse) = make()
        service.start(config: config(mouse: button))
        var it = service.events.makeAsyncIterator()
        mouse.sendDown(at: .zero)
        guard case let .down(source, _, _)? = await it.next() else { return XCTFail() }

        service.stop()
        let next3 = await it.next()
        XCTAssertEqual(isCancel(next3), source)
        XCTAssertGreaterThan(mouse.stopCount, 0)

        // The cleared source must not be cancelled again by a rebind or a disable.
        mouse.fireDisabled(.timeout)
        service.start(config: config(mouse: button))
        mouse.sendDown(at: .zero)
        guard case .down? = await it.next() else { return XCTFail("stale source cancelled") }
    }

    @MainActor
    func testUpdateConfigDoesNotStartStoppedService() {
        let (service, ctx, glob, mouse) = make()
        service.updateConfig(config(keyboard: key, mouse: button))
        XCTAssertEqual(ctx.startCount + glob.startCount + mouse.startCount, 0)

        service.start(config: config())
        service.stop()
        service.updateConfig(config(keyboard: key, mouse: button))
        XCTAssertEqual(ctx.startCount + glob.startCount + mouse.startCount, 0)

        // The stored config applies on the next explicit start.
        service.start(config: config(keyboard: key, mouse: button))
        XCTAssertEqual(ctx.startCount, 1)
        XCTAssertEqual(mouse.startCount, 1)
    }

    @MainActor
    func testRebindingStillCancelsHeldSource() async {
        let (service, _, _, mouse) = make()
        service.start(config: config(mouse: button))
        var it = service.events.makeAsyncIterator()
        mouse.sendDown(at: .zero)
        guard case let .down(source, _, _)? = await it.next() else { return XCTFail() }
        service.updateConfig(config(mouse: .mouseButton(buttonNumber: 5, mode: .holdRelease)))
        let next4 = await it.next()
        XCTAssertEqual(isCancel(next4), source)
        XCTAssertEqual(mouse.startCount, 2)
    }
}

@MainActor
private final class SvcKeyboardMonitor: KeyboardTriggerMonitoring {
    private var onDown: (() -> Void)?
    private var onDisabled: ((InputTapDisableReason) -> Void)?
    private var onInstallFailed: (() -> Void)?
    private(set) var startCount = 0, stopCount = 0, resumeCount = 0

    func start(keyCode: UInt16, modifiers: UInt, onDown: @escaping () -> Void, onUp: @escaping () -> Void) {
        startCount += 1; self.onDown = onDown
    }
    func stop() { stopCount += 1; onDown = nil }
    func resume() { resumeCount += 1 }
    func setFaultHandlers(onDisabled: @escaping (InputTapDisableReason) -> Void,
                          onInstallFailed: @escaping () -> Void) {
        self.onDisabled = onDisabled; self.onInstallFailed = onInstallFailed
    }
    func sendDown() { onDown?() }
    func fireDisabled(_ r: InputTapDisableReason) { onDisabled?(r) }
}

@MainActor
private final class SvcMouseMonitor: MouseButtonTriggerMonitoring {
    private var onDown: ((CGPoint) -> Void)?
    private var onDisabled: ((InputTapDisableReason) -> Void)?
    private var onInstallFailed: (() -> Void)?
    private(set) var startCount = 0, stopCount = 0, resumeCount = 0

    func start(buttonNumber: Int, onDown: @escaping (CGPoint) -> Void,
               onDragged: @escaping (CGPoint) -> Void, onUp: @escaping (CGPoint) -> Void) {
        startCount += 1; self.onDown = onDown
    }
    func stop() { stopCount += 1; onDown = nil }
    func resume() { resumeCount += 1 }
    func setFaultHandlers(onDisabled: @escaping (InputTapDisableReason) -> Void,
                          onInstallFailed: @escaping () -> Void) {
        self.onDisabled = onDisabled; self.onInstallFailed = onInstallFailed
    }
    func sendDown(at p: CGPoint) { onDown?(p) }
    func fireDisabled(_ r: InputTapDisableReason) { onDisabled?(r) }
    func fireInstallFailed() { onInstallFailed?() }
}

@MainActor
private final class SvcTrackpadMonitor: TrackpadTapTriggerMonitoring {
    private var onTap: ((CGPoint) -> Void)?
    private var onDisabled: ((InputTapDisableReason) -> Void)?
    private var onInstallFailed: (() -> Void)?
    private(set) var startCount = 0, stopCount = 0, resumeCount = 0
    var failInstallOnStart = false
    var capturedOnTap: ((CGPoint) -> Void)? { onTap }

    func start(onTap: @escaping (CGPoint) -> Void) {
        startCount += 1; self.onTap = onTap
        if failInstallOnStart { onInstallFailed?() }
    }
    func stop() { stopCount += 1; onTap = nil }
    func resume() { resumeCount += 1 }
    func setFaultHandlers(onDisabled: @escaping (InputTapDisableReason) -> Void,
                          onInstallFailed: @escaping () -> Void) {
        self.onDisabled = onDisabled; self.onInstallFailed = onInstallFailed
    }
    func sendTap(at p: CGPoint) { onTap?(p) }
    func fireDisabled(_ r: InputTapDisableReason) { onDisabled?(r) }
}

final class TrackpadHUDOwnershipTests: XCTestCase {
    private let pad = TriggerSource(route: .contextual, physicalSource: .trackpadThreeFingerTap)
    private let keyContextual = TriggerSource(route: .contextual, physicalSource: .keyboard(keyCode: 96, modifiers: 0))
    private let keyGlobal = TriggerSource(route: .global, physicalSource: .keyboard(keyCode: 97, modifiers: 0))

    private func down(_ s: TriggerSource, _ m: TriggerMode) -> TriggerEvent {
        .down(source: s, mode: m, pointerLocation: .zero)
    }

    func testSecondTrackpadTapWhileVisibleDismisses() {
        var o = HUDInvocationOwnership()
        XCTAssertEqual(o.handle(down(pad, .tapToggle)), .show)
        XCTAssertEqual(o.handle(down(pad, .tapToggle)), .dismiss)
    }

    func testTrackpadTapDismissesKeyboardHoldAndKeyboardReleaseIsIgnored() {
        var o = HUDInvocationOwnership()
        XCTAssertEqual(o.handle(down(keyContextual, .holdRelease)), .show)
        XCTAssertEqual(o.handle(down(pad, .tapToggle)), .dismiss)
        XCTAssertEqual(o.handle(.up(source: keyContextual, mode: .holdRelease, pointerLocation: .zero)), .ignore)
    }

    func testTrackpadTapReplacesVisibleGlobalRoute() {
        var o = HUDInvocationOwnership()
        XCTAssertEqual(o.handle(down(keyGlobal, .tapToggle)), .show)
        XCTAssertEqual(o.handle(down(pad, .tapToggle)), .replace)
    }
}
