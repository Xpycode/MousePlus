import Foundation

/// Headless presentation for the Settings "Trackpad Trigger" section. Warnings
/// appear only while the option is on, and never disable it.
struct TrackpadTriggerSettingsPresentation: Equatable {
    enum Warning: Equatable, CaseIterable {
        case lookUpConflict
        case threeFingerDrag
        case couldNotStart

        var text: String {
            switch self {
            case .lookUpConflict:
                "A three-finger tap will also trigger Look up. To avoid that, open System Settings → "
                    + "Trackpad → Point & Click and change “Look up & data detectors”. "
                    + "MousePlus leaves system settings unchanged."
            case .threeFingerDrag:
                "Three-finger drag is on. Using it together with this trigger is untested: taps may be "
                    + "missed or drags may open the ring. The setting is in System Settings → "
                    + "Accessibility → Pointer Control → Trackpad Options."
            case .couldNotStart:
                "The trackpad trigger could not be started because macOS did not allow MousePlus to "
                    + "listen for trackpad gestures. Try turning this option off and on again, "
                    + "or relaunch MousePlus."
            }
        }
    }

    static let sectionTitle = "Trackpad Trigger"
    static let checkboxTitle = "Open with a three-finger tap"
    static let caption = "Needs a built-in or Magic Trackpad. Tap lightly with three fingers to open, "
        + "tap again to close."

    let warnings: [Warning]

    init(isEnabled: Bool, conflicts: TrackpadSettingsConflicts, state: TrackpadListenerState) {
        guard isEnabled else {
            warnings = []
            return
        }
        var result: [Warning] = []
        if conflicts.lookUpByThreeFingerTap { result.append(.lookUpConflict) }
        if conflicts.threeFingerDrag { result.append(.threeFingerDrag) }
        if state == .couldNotStart { result.append(.couldNotStart) }
        warnings = result
    }
}
