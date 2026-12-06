import Foundation
import Observation

/// Observable mirror of the three-finger tap listener state for the Settings UI.
@MainActor
@Observable
final class TrackpadTriggerStatus {
    static let shared = TrackpadTriggerStatus()

    private(set) var state: TrackpadListenerState = .off

    init() {}

    func update(_ newState: TrackpadListenerState) {
        guard newState != state else { return }
        state = newState
    }
}
