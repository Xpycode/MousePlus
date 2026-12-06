import AppKit

/// Stable identity of the physical control that produced an event.
enum TriggerPhysicalSource: Equatable, Hashable, Sendable {
    case keyboard(keyCode: UInt16, modifiers: UInt)
    case mouseButton(buttonNumber: Int)
    case trackpadThreeFingerTap
}

/// Route and physical origin travel together on every event. Keeping this as
/// the existing event case's `source` value preserves source compatibility for
/// the current AppDelegate while exposing the ownership key needed by Task 3.1.
struct TriggerSource: Equatable, Hashable, Sendable {
    let route: HUDInvocationRoute
    let physicalSource: TriggerPhysicalSource

    func hash(into hasher: inout Hasher) {
        hasher.combine(route.rawValue)
        hasher.combine(physicalSource)
    }
}

/// A unified trigger event from any source.
/// `mode` tells the consumer how to interpret the press/release:
/// hold-release acts on both `.down` and `.up`; tap-toggle acts only on `.down`.
enum TriggerEvent: Sendable {
    case down(source: TriggerSource, mode: TriggerMode, pointerLocation: CGPoint)
    case moved(source: TriggerSource, mode: TriggerMode, pointerLocation: CGPoint)
    case up(source: TriggerSource, mode: TriggerMode, pointerLocation: CGPoint)
    /// A held binding was removed or replaced before its native release.
    case cancel(source: TriggerSource)
}

/// Observable state of the three-finger tap listener, for the app's status UI.
enum TrackpadListenerState: Equatable, Sendable {
    case off, running, couldNotStart
}

/// Owns the active trigger bindings and emits a unified event stream.
///
/// Replaces the older single-purpose `HotkeyService`. All three HUD monitors
/// are internal; consumers just observe `events` and react to `.down` / `.up`
/// regardless of origin.
@MainActor
final class TriggerService {
    let events: AsyncStream<TriggerEvent>
    private let continuation: AsyncStream<TriggerEvent>.Continuation

    private let contextualKeyboardMonitor: any KeyboardTriggerMonitoring
    private let globalKeyboardMonitor: any KeyboardTriggerMonitoring
    private let mouseButtonMonitor: any MouseButtonTriggerMonitoring
    private let trackpadTapMonitor: any TrackpadTapTriggerMonitoring
    private var isStartingTrackpadMonitor = false
    private var trackpadInstallFailedDuringStart = false
    private var currentConfig: TriggersConfig = .default
    private var isRunning = false
    private var activeContextualKeyboardSource: TriggerSource?
    private var activeGlobalKeyboardSource: TriggerSource?
    private var activeMouseSource: TriggerSource?

    /// A tap was disabled by macOS. The held invocation (if any) has already
    /// been cancelled; the tap stays disabled until `resume()`.
    var onDisabled: ((InputTapDisableReason) -> Void)?
    /// A consuming tap could not be installed. No fallback is installed.
    var onInstallFailed: (() -> Void)?
    /// Trackpad faults are reported separately; the trackpad never holds a source,
    /// so a disable cancels nothing and the listener stays off until `resume()`.
    var onTrackpadDisabled: ((InputTapDisableReason) -> Void)?
    var onTrackpadInstallFailed: (() -> Void)?
    private(set) var trackpadListenerState: TrackpadListenerState = .off
    var onTrackpadListenerStateChange: ((TrackpadListenerState) -> Void)?

    init(
        contextualKeyboardMonitor: (any KeyboardTriggerMonitoring)? = nil,
        globalKeyboardMonitor: (any KeyboardTriggerMonitoring)? = nil,
        mouseButtonMonitor: (any MouseButtonTriggerMonitoring)? = nil,
        trackpadTapMonitor: (any TrackpadTapTriggerMonitoring)? = nil
    ) {
        let (events, continuation) = AsyncStream<TriggerEvent>.makeStream()
        self.events = events
        self.continuation = continuation
        self.contextualKeyboardMonitor = contextualKeyboardMonitor ?? KeyboardTriggerMonitor()
        self.globalKeyboardMonitor = globalKeyboardMonitor ?? KeyboardTriggerMonitor()
        self.mouseButtonMonitor = mouseButtonMonitor ?? MouseButtonTriggerMonitor()
        self.trackpadTapMonitor = trackpadTapMonitor ?? TrackpadTapTriggerMonitor()
        wireFaultHandlers()
    }

    private func wireFaultHandlers() {
        contextualKeyboardMonitor.setFaultHandlers(
            onDisabled: { [weak self] reason in
                guard let self else { return }
                self.cancelHeld(&self.activeContextualKeyboardSource)
                self.onDisabled?(reason)
            },
            onInstallFailed: { [weak self] in self?.onInstallFailed?() }
        )
        globalKeyboardMonitor.setFaultHandlers(
            onDisabled: { [weak self] reason in
                guard let self else { return }
                self.cancelHeld(&self.activeGlobalKeyboardSource)
                self.onDisabled?(reason)
            },
            onInstallFailed: { [weak self] in self?.onInstallFailed?() }
        )
        mouseButtonMonitor.setFaultHandlers(
            onDisabled: { [weak self] reason in
                guard let self else { return }
                self.cancelHeld(&self.activeMouseSource)
                self.onDisabled?(reason)
            },
            onInstallFailed: { [weak self] in self?.onInstallFailed?() }
        )
        trackpadTapMonitor.setFaultHandlers(
            onDisabled: { [weak self] reason in self?.onTrackpadDisabled?(reason) },
            onInstallFailed: { [weak self] in
                guard let self else { return }
                if self.isStartingTrackpadMonitor {
                    self.trackpadInstallFailedDuringStart = true
                } else {
                    self.setTrackpadListenerState(.couldNotStart)
                }
                self.onTrackpadInstallFailed?()
            }
        )
    }

    private func setTrackpadListenerState(_ state: TrackpadListenerState) {
        guard state != trackpadListenerState else { return }
        trackpadListenerState = state
        onTrackpadListenerStateChange?(state)
    }

    private func cancelHeld(_ source: inout TriggerSource?) {
        if let held = takeActiveSource(&source) {
            continuation.yield(.cancel(source: held))
        }
    }

    /// Re-enables every tap after an explicit decision to continue.
    func resume() {
        guard isRunning else { return }
        contextualKeyboardMonitor.resume()
        globalKeyboardMonitor.resume()
        mouseButtonMonitor.resume()
        trackpadTapMonitor.resume()
    }

    func start(config: TriggersConfig) {
        currentConfig = config
        isRunning = true
        applyConfig()
    }

    func updateConfig(_ config: TriggersConfig) {
        // A stopped service stays stopped (teardown must not be undone by a
        // later configuration change); the config is applied on the next start.
        guard isRunning else {
            currentConfig = config
            return
        }
        guard config != currentConfig else { return }
        let previous = currentConfig
        currentConfig = config

        if previous.keyboard != config.keyboard {
            if let source = takeActiveSource(&activeContextualKeyboardSource) {
                continuation.yield(.cancel(source: source))
            }
            contextualKeyboardMonitor.stop()
            startContextualKeyboardMonitor()
        }
        if previous.mouseButton != config.mouseButton {
            if let source = takeActiveSource(&activeMouseSource) {
                continuation.yield(.cancel(source: source))
            }
            mouseButtonMonitor.stop()
            startMouseButtonMonitor()
        }
        // Contextual edits restart Global only when they actually change its
        // effective binding (for example by creating/removing a collision).
        if effectiveGlobalBinding(in: previous) != effectiveGlobalBinding(in: config) {
            if let source = takeActiveSource(&activeGlobalKeyboardSource) {
                continuation.yield(.cancel(source: source))
            }
            globalKeyboardMonitor.stop()
            startGlobalKeyboardMonitor()
        }
        if previous.trackpadThreeFingerTap != config.trackpadThreeFingerTap {
            trackpadTapMonitor.stop()
            startTrackpadTapMonitor()
        }
    }

    func stop() {
        isRunning = false
        stopMonitors()
        cancelHeld(&activeContextualKeyboardSource)
        cancelHeld(&activeGlobalKeyboardSource)
        cancelHeld(&activeMouseSource)
        setTrackpadListenerState(.off)
    }

    private func stopMonitors() {
        contextualKeyboardMonitor.stop()
        globalKeyboardMonitor.stop()
        mouseButtonMonitor.stop()
        trackpadTapMonitor.stop()
    }

    private func takeActiveSource(_ source: inout TriggerSource?) -> TriggerSource? {
        let active = source
        source = nil
        return active
    }

    private func effectiveGlobalBinding(in config: TriggersConfig) -> TriggerBinding {
        guard HUDTriggerRouting.collision(
            globalHUDShortcut: config.globalHUDShortcut,
            contextualKeyboard: config.keyboard
        ) == nil else { return .none }
        return config.globalHUDShortcut
    }

    private func applyConfig() {
        stopMonitors()

        startContextualKeyboardMonitor()
        startGlobalKeyboardMonitor()
        startMouseButtonMonitor()
        startTrackpadTapMonitor()
    }

    private func startContextualKeyboardMonitor() {
        if case let .keyboard(keyCode, modifiers, mode) = currentConfig.keyboard {
            let source = TriggerSource(
                route: .contextual,
                physicalSource: .keyboard(keyCode: keyCode, modifiers: modifiers)
            )
            contextualKeyboardMonitor.start(
                keyCode: keyCode,
                modifiers: modifiers,
                onDown: { [weak self] in
                    self?.activeContextualKeyboardSource = source
                    self?.continuation.yield(.down(
                        source: source, mode: mode, pointerLocation: NSEvent.mouseLocation
                    ))
                },
                onUp: { [weak self] in
                    self?.activeContextualKeyboardSource = nil
                    self?.continuation.yield(.up(
                        source: source, mode: mode, pointerLocation: NSEvent.mouseLocation
                    ))
                }
            )
        }
    }

    private func startGlobalKeyboardMonitor() {
        if case let .keyboard(keyCode, modifiers, mode) = currentConfig.globalHUDShortcut,
           HUDTriggerRouting.collision(
               globalHUDShortcut: currentConfig.globalHUDShortcut,
               contextualKeyboard: currentConfig.keyboard
           ) == nil {
            let source = TriggerSource(
                route: .global,
                physicalSource: .keyboard(keyCode: keyCode, modifiers: modifiers)
            )
            globalKeyboardMonitor.start(
                keyCode: keyCode,
                modifiers: modifiers,
                onDown: { [weak self] in
                    self?.activeGlobalKeyboardSource = source
                    self?.continuation.yield(.down(
                        source: source, mode: mode, pointerLocation: NSEvent.mouseLocation
                    ))
                },
                onUp: { [weak self] in
                    self?.activeGlobalKeyboardSource = nil
                    self?.continuation.yield(.up(
                        source: source, mode: mode, pointerLocation: NSEvent.mouseLocation
                    ))
                }
            )
        }
    }

    private func startTrackpadTapMonitor() {
        guard currentConfig.trackpadThreeFingerTap else {
            setTrackpadListenerState(.off)
            return
        }
        let source = TriggerSource(route: .contextual, physicalSource: .trackpadThreeFingerTap)
        isStartingTrackpadMonitor = true
        trackpadInstallFailedDuringStart = false
        trackpadTapMonitor.start(onTap: { [weak self] pointerLocation in
            guard let self, self.isRunning else { return }
            self.continuation.yield(.down(
                source: source, mode: .tapToggle, pointerLocation: pointerLocation
            ))
        })
        isStartingTrackpadMonitor = false
        // Only the final outcome of a start is reported (no transient .running).
        setTrackpadListenerState(trackpadInstallFailedDuringStart ? .couldNotStart : .running)
    }

    private func startMouseButtonMonitor() {
        if case let .mouseButton(buttonNumber, mode) = currentConfig.mouseButton {
            let source = TriggerSource(
                route: .contextual,
                physicalSource: .mouseButton(buttonNumber: buttonNumber)
            )
            mouseButtonMonitor.start(
                buttonNumber: buttonNumber,
                onDown: { [weak self] pointerLocation in
                    self?.activeMouseSource = source
                    self?.continuation.yield(.down(
                        source: source, mode: mode, pointerLocation: pointerLocation
                    ))
                },
                onDragged: { [weak self] pointerLocation in
                    self?.continuation.yield(.moved(
                        source: source, mode: mode, pointerLocation: pointerLocation
                    ))
                },
                onUp: { [weak self] pointerLocation in
                    self?.activeMouseSource = nil
                    self?.continuation.yield(.up(
                        source: source, mode: mode, pointerLocation: pointerLocation
                    ))
                }
            )
        }
    }
}

@MainActor
protocol KeyboardTriggerMonitoring: AnyObject {
    func start(
        keyCode: UInt16,
        modifiers: UInt,
        onDown: @escaping () -> Void,
        onUp: @escaping () -> Void
    )
    func stop()
    func resume()
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    )
}

extension KeyboardTriggerMonitoring {
    func resume() {}
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    ) {}
}

extension KeyboardTriggerMonitor: KeyboardTriggerMonitoring {
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    ) {
        self.onDisabled = onDisabled
        self.onInstallFailed = onInstallFailed
    }
}

@MainActor
protocol MouseButtonTriggerMonitoring: AnyObject {
    func start(
        buttonNumber: Int,
        onDown: @escaping (CGPoint) -> Void,
        onDragged: @escaping (CGPoint) -> Void,
        onUp: @escaping (CGPoint) -> Void
    )
    func stop()
    func resume()
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    )
}

extension MouseButtonTriggerMonitoring {
    func resume() {}
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    ) {}
}

extension MouseButtonTriggerMonitor: MouseButtonTriggerMonitoring {
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    ) {
        self.onDisabled = onDisabled
        self.onInstallFailed = onInstallFailed
    }
}

@MainActor
protocol TrackpadTapTriggerMonitoring: AnyObject {
    func start(onTap: @escaping (CGPoint) -> Void)
    func stop()
    func resume()
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    )
}

extension TrackpadTapTriggerMonitor: TrackpadTapTriggerMonitoring {
    func setFaultHandlers(
        onDisabled: @escaping (InputTapDisableReason) -> Void,
        onInstallFailed: @escaping () -> Void
    ) {
        self.onDisabled = onDisabled
        self.onInstallFailed = onInstallFailed
    }
}
