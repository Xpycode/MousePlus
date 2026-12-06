import AppKit
import OSLog

@MainActor
protocol TrackpadTapTapping: AnyObject {
    func start(handler: @escaping (CGEventType, CGEvent) -> Void) throws
    /// Explicit re-enable after a reported disable; never called implicitly.
    func reenable()
    func stop()
}

/// Receives the options so a test can assert that the listener asks for `.listenOnly`.
typealias TrackpadTapFactory = @MainActor (
    CGEventMask, @escaping CGEventTapCallBack, UnsafeMutableRawPointer, CGEventTapOptions
) -> (any InputTapHandle)?

private let trackpadTapCallback: CGEventTapCallBack = { _, type, event, context in
    guard let context else { return Unmanaged.passUnretained(event) }
    return MainActor.assumeIsolated {
        let tap = Unmanaged<SystemTrackpadTapListener>
            .fromOpaque(context).takeUnretainedValue()
        // Bind once: stop() may nil `handler` while the closure is running.
        let handler = tap.handler
        handler?(type, event)
        // Listen-only: the event is never altered or consumed.
        return Unmanaged.passUnretained(event)
    }
}

/// Listen-only tap on gesture events (raw type 29) and mouse-downs. Listen-only
/// needs no active-tap privileges and can never swallow or delay input.
@MainActor
final class SystemTrackpadTapListener: TrackpadTapTapping {
    nonisolated static let gestureEventRawType: UInt32 = 29
    /// Gesture events plus left/right/other mouse-downs, nothing else.
    nonisolated static let eventMask: CGEventMask = [
        gestureEventRawType,
        CGEventType.leftMouseDown.rawValue,
        CGEventType.rightMouseDown.rawValue,
        CGEventType.otherMouseDown.rawValue,
    ].reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }

    private var handle: (any InputTapHandle)?
    fileprivate var handler: ((CGEventType, CGEvent) -> Void)?
    private let registry: InputTapRegistry
    private let factory: TrackpadTapFactory

    init(
        registry: InputTapRegistry? = nil,
        factory: @escaping TrackpadTapFactory = { mask, callback, userInfo, options in
            SystemEventTapHandle.create(
                mask: mask, callback: callback, userInfo: userInfo, options: options)
        }
    ) {
        self.registry = registry ?? .shared
        self.factory = factory
    }

    func start(handler: @escaping (CGEventType, CGEvent) -> Void) throws {
        stop()
        self.handler = handler
        guard let handle = factory(
            Self.eventMask, trackpadTapCallback, Unmanaged.passUnretained(self).toOpaque(),
            .listenOnly
        ) else {
            self.handler = nil
            throw NSError(domain: "MousePlus.TrackpadTapListener", code: 1)
        }
        self.handle = handle
        registry.register(handle)
        handle.setEnabled(true)
    }

    func reenable() {
        handle?.setEnabled(true)
    }

    func stop() {
        if let handle {
            // Invalidation alone destroys the tap; no disable IPC (see InputTapRegistry).
            handle.invalidate()
            registry.unregister(handle)
        }
        handle = nil
        handler = nil
    }
}

/// Converts gesture events into contact frames. Maps each `NSTouch.identity` to a
/// small Int that is stable only until `reset()`.
@MainActor
final class NSTouchContactReader {
    private var identities: [(identity: NSObjectProtocol, id: Int)] = []
    private var nextID = 0

    func contacts(from event: CGEvent) -> [ThreeFingerTapClassifier.Contact] {
        guard let nsEvent = NSEvent(cgEvent: event) else { return [] }
        let touches = nsEvent.touches(matching: .any, in: nil)
        let activePhases: NSTouch.Phase = [.began, .moved, .stationary]
        // NSTouch.deviceSize is in points at 72 per inch.
        let mmPerPoint = 25.4 / 72.0
        return touches.map { touch in
            let p = touch.normalizedPosition
            let size = touch.deviceSize
            return ThreeFingerTapClassifier.Contact(
                id: id(for: touch.identity), x: p.x, y: p.y,
                xMM: size.width > 0 ? p.x * size.width * mmPerPoint : nil,
                yMM: size.height > 0 ? p.y * size.height * mmPerPoint : nil,
                isDown: !touch.phase.intersection(activePhases).isEmpty)
        }
    }

    func reset() {
        identities.removeAll()
        nextID = 0
    }

    private func id(for identity: NSObjectProtocol) -> Int {
        if let hit = identities.first(where: { $0.identity.isEqual(identity) }) { return hit.id }
        nextID += 1
        identities.append((identity, nextID))
        return nextID
    }
}

/// Detects a light three-finger trackpad tap through a listen-only event tap and
/// reports the pointer location. There is no fallback monitor: if the tap cannot
/// be created, `onInstallFailed` fires and nothing else is installed.
@MainActor
final class TrackpadTapTriggerMonitor {
    typealias TouchReader = (CGEvent) -> [ThreeFingerTapClassifier.Contact]
    /// Schedules a repeating poll and returns a closure that cancels it.
    typealias IdleScheduler = @MainActor (
        _ interval: TimeInterval, _ fire: @escaping @MainActor () -> Void
    ) -> () -> Void

    static let idlePollInterval: TimeInterval = 0.1
    private static let log = Logger(subsystem: "com.xpycode.MousePlus", category: "TrackpadTrigger")

    private let tap: any TrackpadTapTapping
    private let touchReader: TouchReader
    private let resetTouchReader: () -> Void
    private let clock: () -> TimeInterval
    private let scheduleIdlePoll: IdleScheduler
    private let isRecording: @MainActor () -> Bool
    private let pointerLocation: @MainActor () -> CGPoint

    private var classifier = ThreeFingerTapClassifier()
    private var cancelIdlePoll: (() -> Void)?
    private var onTap: ((CGPoint) -> Void)?

    /// Called when macOS disables the tap. The monitor does not re-enable it;
    /// the owner decides between `resume()` and teardown.
    var onDisabled: ((InputTapDisableReason) -> Void)?
    var onInstallFailed: (() -> Void)?

    /// - Parameters:
    ///   - pointerLocation: Pointer in Cocoa (bottom-left) screen coordinates at the
    ///     moment a tap completes. Read from `NSEvent.mouseLocation` rather than the
    ///     completing event because an idle-closed tap has no completing event.
    init(
        tap: (any TrackpadTapTapping)? = nil,
        touchReader: TouchReader? = nil,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        scheduleIdlePoll: @escaping IdleScheduler = { interval, fire in
            TrackpadTapTriggerMonitor.timerScheduler(interval, fire)
        },
        isRecording: @escaping @MainActor () -> Bool = {
            TriggerRecorderService.isRecordingKeyboardShortcut
                || TriggerRecorderService.isRecordingMouseButton
        },
        pointerLocation: @escaping @MainActor () -> CGPoint = { NSEvent.mouseLocation }
    ) {
        self.tap = tap ?? SystemTrackpadTapListener()
        if let touchReader {
            self.touchReader = touchReader
            self.resetTouchReader = {}
        } else {
            let reader = NSTouchContactReader()
            self.touchReader = { reader.contacts(from: $0) }
            self.resetTouchReader = { reader.reset() }
        }
        self.clock = clock
        self.scheduleIdlePoll = scheduleIdlePoll
        self.isRecording = isRecording
        self.pointerLocation = pointerLocation
    }

    func start(onTap: @escaping (CGPoint) -> Void) {
        stop()
        self.onTap = onTap
        do {
            try tap.start { [weak self] type, event in
                self?.handle(type: type, event: event)
            }
        } catch {
            Self.log.error("Could not install listen-only trackpad tap: \(error.localizedDescription)")
            stop()
            onInstallFailed?()
        }
    }

    /// Re-enables a tap that was reported disabled.
    func resume() {
        tap.reenable()
    }

    func stop() {
        tap.stop()
        onTap = nil
        resetSequence()
    }

    static func timerScheduler(
        _ interval: TimeInterval, _ fire: @escaping @MainActor () -> Void
    ) -> () -> Void {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { fire() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }

    private func resetSequence() {
        classifier.reset()
        resetTouchReader()
        cancelIdlePoll?()
        cancelIdlePoll = nil
    }

    private func handle(type: CGEventType, event: CGEvent) {
        guard onTap != nil else { return }
        if let reason = InputTapDisableReason(eventType: type) {
            Self.log.error("Trackpad tap disabled by macOS: \(String(describing: reason))")
            resetSequence()
            onDisabled?(reason)
            return
        }
        switch type.rawValue {
        case SystemTrackpadTapListener.gestureEventRawType:
            // Only gesture events are converted to NSEvent. A gesture event with
            // no touches says nothing about the fingers; feeding it would read as
            // "all lifted" and close a swipe early (the spike skips these too).
            let contacts = touchReader(event)
            guard !contacts.isEmpty else { return }
            let completed = classifier.feed(time: clock(), contacts: contacts)
            finishFrame(completed: completed)
        case CGEventType.leftMouseDown.rawValue,
             CGEventType.rightMouseDown.rawValue,
             CGEventType.otherMouseDown.rawValue:
            classifier.noteClick()
        default:
            break
        }
    }

    private func finishFrame(completed: Bool) {
        if completed {
            resetTouchReader()
            cancelIdlePoll?()
            cancelIdlePoll = nil
            emitTap()
        } else if classifier.isTracking, cancelIdlePoll == nil {
            cancelIdlePoll = scheduleIdlePoll(Self.idlePollInterval) { [weak self] in
                self?.pollIdle()
            }
        }
    }

    private func pollIdle() {
        let closed = classifier.closeIfIdle(now: clock())
        guard closed || !classifier.isTracking else { return }
        resetTouchReader()
        cancelIdlePoll?()
        cancelIdlePoll = nil
        if closed { emitTap() }
    }

    private func emitTap() {
        guard !isRecording() else { return }
        onTap?(pointerLocation())
    }
}
