import AppKit
import XCTest
@testable import MousePlus

final class TrackpadTapTriggerMonitorTests: XCTestCase {
    private typealias Contact = ThreeFingerTapClassifier.Contact

    @MainActor
    private final class Harness {
        let tap = FakeTrackpadTap()
        var clock: TimeInterval = 0
        var frames: [[Contact]] = []
        var readerCalls = 0
        var recording = false
        var scheduled: [() -> Void] = []
        var cancelCount = 0
        var taps: [CGPoint] = []
        var monitor: TrackpadTapTriggerMonitor!

        init() {
            monitor = TrackpadTapTriggerMonitor(
                tap: tap,
                touchReader: { [unowned self] _ in
                    readerCalls += 1
                    return frames.isEmpty ? [] : frames.removeFirst()
                },
                clock: { [unowned self] in clock },
                scheduleIdlePoll: { [unowned self] _, fire in
                    scheduled.append(fire)
                    return { [unowned self] in cancelCount += 1 }
                },
                isRecording: { [unowned self] in recording },
                pointerLocation: { CGPoint(x: 7, y: 9) })
            monitor.start { [unowned self] in taps.append($0) }
        }
    }

    private func fingers(_ n: Int, down: Bool = true) -> [Contact] {
        (1...max(n, 1)).prefix(n).map {
            Contact(id: $0, x: 0.5, y: 0.5, xMM: 50, yMM: 40, isDown: down)
        }
    }

    // MARK: Listener

    func testEventMaskIsGestureAndMouseDownsOnly() {
        let expected: CGEventMask = (1 << 29) | (1 << 1) | (1 << 3) | (1 << 25)
        XCTAssertEqual(SystemTrackpadTapListener.eventMask, expected)
    }

    @MainActor
    func testListenerIsListenOnlyAndRegistersThenUnregistersAndInvalidates() throws {
        let registry = InputTapRegistry()
        let handle = FakeTapHandle()
        var seenOptions: [CGEventTapOptions] = []
        var seenMask: CGEventMask = 0
        let listener = SystemTrackpadTapListener(registry: registry) { mask, _, _, options in
            seenOptions.append(options)
            seenMask = mask
            return handle
        }
        try listener.start { _, _ in }
        XCTAssertEqual(seenOptions, [.listenOnly])
        XCTAssertEqual(seenMask, SystemTrackpadTapListener.eventMask)
        XCTAssertEqual(registry.registeredCount, 1)
        XCTAssertTrue(handle.isEnabled)
        listener.stop()
        XCTAssertEqual(registry.registeredCount, 0)
        XCTAssertEqual(handle.invalidateCount, 1)
    }

    @MainActor
    func testListenerRefusedCreationThrowsAndRegistersNothing() {
        let registry = InputTapRegistry()
        let listener = SystemTrackpadTapListener(registry: registry) { _, _, _, _ in nil }
        XCTAssertThrowsError(try listener.start { _, _ in })
        XCTAssertEqual(registry.registeredCount, 0)
    }

    @MainActor
    func testListenerStartTwiceReplacesPreviousTap() throws {
        let registry = InputTapRegistry()
        var handles: [FakeTapHandle] = []
        let listener = SystemTrackpadTapListener(registry: registry) { _, _, _, _ in
            let h = FakeTapHandle(); handles.append(h); return h
        }
        try listener.start { _, _ in }
        try listener.start { _, _ in }
        XCTAssertEqual(handles.count, 2)
        XCTAssertEqual(handles[0].invalidateCount, 1)
        XCTAssertEqual(registry.registeredCount, 1)
        listener.stop()
    }

    // MARK: Monitor

    @MainActor
    func testInstallFailureReportedOnceWithNoFallback() {
        let tap = FakeTrackpadTap()
        tap.failStart = true
        let monitor = TrackpadTapTriggerMonitor(tap: tap)
        var failures = 0
        monitor.onInstallFailed = { failures += 1 }
        monitor.start { _ in XCTFail() }
        XCTAssertEqual(failures, 1)
        XCTAssertNil(tap.handler)
        XCTAssertEqual(tap.startCount, 1)
    }

    @MainActor
    func testDisableReportsReasonResetsClassifierAndNeverReenables() throws {
        for (type, reason) in [(CGEventType.tapDisabledByTimeout, InputTapDisableReason.timeout),
                               (.tapDisabledByUserInput, .userInput)] {
            let h = Harness()
            var reasons: [InputTapDisableReason] = []
            h.monitor.onDisabled = { reasons.append($0) }
            h.frames = [fingers(3)]
            try h.tap.sendGesture()
            XCTAssertEqual(h.scheduled.count, 1)
            try h.tap.send(type)
            XCTAssertEqual(reasons, [reason])
            XCTAssertEqual(h.tap.reenableCount, 0)
            XCTAssertEqual(h.cancelCount, 1)
            // The sequence was reset: an all-up frame alone starts nothing.
            h.clock = 0.1
            h.frames = [fingers(3, down: false)]
            try h.tap.sendGesture()
            XCTAssertTrue(h.taps.isEmpty)
            h.monitor.resume()
            XCTAssertEqual(h.tap.reenableCount, 1)
        }
    }

    @MainActor
    func testCompletedTapEmitsExactlyOnceAtPointer() throws {
        let h = Harness()
        h.frames = [fingers(3), fingers(3, down: false)]
        h.clock = 0; try h.tap.sendGesture()
        h.clock = 0.1; try h.tap.sendGesture()
        XCTAssertEqual(h.taps, [CGPoint(x: 7, y: 9)])
        h.clock = 5
        h.scheduled.forEach { $0() }
        XCTAssertEqual(h.taps.count, 1)
    }

    @MainActor
    func testGestureEventWithoutTouchesDoesNotCloseSequence() throws {
        // A touchless gesture event mid-swipe must not read as "all fingers up".
        let h = Harness()
        let moved = (1...3).map { Contact(id: $0, x: 0.6, y: 0.5, xMM: 60, yMM: 40, isDown: true) }
        h.frames = [fingers(3), [], moved, fingers(3, down: false)]
        h.clock = 0; try h.tap.sendGesture()
        h.clock = 0.05; try h.tap.sendGesture()
        h.clock = 0.1; try h.tap.sendGesture()
        h.clock = 0.15; try h.tap.sendGesture()
        XCTAssertEqual(h.taps, [], "the swipe moved 10 mm, so nothing opens")
    }

    @MainActor
    func testTapWhileRecordingEmitsNothing() throws {
        let h = Harness()
        h.recording = true
        h.frames = [fingers(3), fingers(3, down: false)]
        h.clock = 0; try h.tap.sendGesture()
        h.clock = 0.1; try h.tap.sendGesture()
        XCTAssertTrue(h.taps.isEmpty)
    }

    @MainActor
    func testMouseDownDuringSequenceCancelsTap() throws {
        for type in [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown] {
            let h = Harness()
            h.frames = [fingers(3), fingers(3, down: false)]
            h.clock = 0; try h.tap.sendGesture()
            try h.tap.sendMouseDown(type)
            h.clock = 0.1; try h.tap.sendGesture()
            XCTAssertTrue(h.taps.isEmpty, "\(type)")
        }
    }

    @MainActor
    func testTouchReaderRunsOnlyForGestureEvents() throws {
        let h = Harness()
        try h.tap.sendMouseDown(.leftMouseDown)
        try h.tap.sendMouseDown(.rightMouseDown)
        try h.tap.send(.mouseMoved)
        try h.tap.send(.tapDisabledByTimeout)
        XCTAssertEqual(h.readerCalls, 0)
        try h.tap.sendGesture()
        XCTAssertEqual(h.readerCalls, 1)
    }

    @MainActor
    func testIdleCloseEmitsTapWhenFinalFrameNeverArrives() throws {
        let h = Harness()
        h.frames = [fingers(3), fingers(3)]
        h.clock = 0; try h.tap.sendGesture()
        h.clock = 0.1; try h.tap.sendGesture()
        XCTAssertEqual(h.scheduled.count, 1, "one poll while tracking")
        h.clock = 0.2
        h.scheduled[0]()
        XCTAssertTrue(h.taps.isEmpty, "not idle long enough")
        h.clock = 1.0
        h.scheduled[0]()
        XCTAssertEqual(h.taps.count, 1)
        XCTAssertEqual(h.cancelCount, 1, "poll stops once the sequence closes")
    }

    @MainActor
    func testStopClearsHandlerClassifierAndIdleTimer() throws {
        let h = Harness()
        h.frames = [fingers(3)]
        try h.tap.sendGesture()
        let handler = try XCTUnwrap(h.tap.handler)
        h.monitor.stop()
        XCTAssertNil(h.tap.handler)
        XCTAssertEqual(h.cancelCount, 1)
        // Late delivery through a retained handler does nothing.
        h.frames = [fingers(3, down: false)]
        h.clock = 0.1
        handler(CGEventType(rawValue: 29)!, CGEvent(source: nil)!)
        XCTAssertTrue(h.taps.isEmpty)
        XCTAssertEqual(h.readerCalls, 1)
    }

    @MainActor
    func testStartTwiceStopsPreviousTap() {
        let h = Harness()
        h.monitor.start { _ in }
        XCTAssertEqual(h.tap.stopCount, 2, "restart stops first (plus initial start)")
        XCTAssertEqual(h.tap.startCount, 2)
    }

    @MainActor
    func testManyGestureEventsStayCheap() throws {
        let h = Harness()
        h.frames = Array(repeating: fingers(2), count: 2000)
        measure {
            for i in 0..<500 { h.clock = Double(i) * 0.001; try? h.tap.sendGesture() }
        }
        XCTAssertEqual(h.scheduled.count, 1)
    }
}

@MainActor
private final class FakeTrackpadTap: TrackpadTapTapping {
    var handler: ((CGEventType, CGEvent) -> Void)?
    var reenableCount = 0
    var startCount = 0
    var stopCount = 0
    var failStart = false

    func start(handler: @escaping (CGEventType, CGEvent) -> Void) throws {
        startCount += 1
        if failStart { throw NSError(domain: "test", code: 1) }
        self.handler = handler
    }
    func reenable() { reenableCount += 1 }
    func stop() { stopCount += 1; handler = nil }

    func send(_ type: CGEventType) throws {
        let event = try XCTUnwrap(CGEvent(source: nil))
        handler?(type, event)
    }
    func sendGesture() throws {
        try send(try XCTUnwrap(CGEventType(rawValue: 29)))
    }
    func sendMouseDown(_ type: CGEventType) throws {
        let button: CGMouseButton = type == .leftMouseDown ? .left : (type == .rightMouseDown ? .right : .center)
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type,
                                          mouseCursorPosition: .zero, mouseButton: button))
        handler?(type, event)
    }
}
