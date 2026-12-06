import Foundation

/// Presentation uses only a durable snapshot; recording and pending edits cannot
/// claim a newly configured trigger or silently change trial instructions.
struct TriggerOnboardingGuidance: Equatable {
    let title: String
    let instructions: String
    let settingsAccess: String

    init(savedTriggers: TriggersConfig?, accessibilityGranted: Bool) {
        if let savedTriggers, case .keyboard = savedTriggers.openSettings {
            settingsAccess = "Return through the MousePlus menu-bar icon → Settings, or press "
                + savedTriggers.openSettings.displayString + "."
        } else {
            settingsAccess = "Return through the MousePlus menu-bar icon → Settings."
        }
        guard let savedTriggers else {
            title = "Trigger setup"
            instructions = "Load your configuration before choosing a trigger. If loading failed, use Retry."
            return
        }
        guard let selected = TriggerOnboardingPolicy.eligibleRingBindings(in: savedTriggers).first else {
            title = "Choose how to open MousePlus"
            instructions = "Use Record below to choose a keyboard shortcut or mouse button, then choose its mode. "
                + "Wait for Saved before trying it."
            return
        }
        title = "Try your saved trigger"
        if selected.slot == .trackpadThreeFingerTap {
            let trial = "Over another app, tap lightly with three fingers on the trackpad to open MousePlus. "
                + "Keep the pointer away from slices and tap again or press Escape to dismiss without choosing an action."
            instructions = accessibilityGranted ? trial
                : "Saved: three-finger tap. Restore Accessibility permission above before trying it. " + trial
            return
        }
        let target = selected.slot == .globalHUD ? "the Global HUD" : "MousePlus"
        let trial: String
        switch selected.binding.mode {
        case .holdRelease:
            trial = "Over another app, hold \(selected.binding.displayString) to open \(target). "
                + "Keep the pointer in the center, away from slices, and press Escape before releasing."
        case .tapToggle:
            trial = "Over another app, tap \(selected.binding.displayString) to open \(target). "
                + "Keep the pointer away from slices and press Escape to dismiss without choosing an action."
        }
        instructions = accessibilityGranted ? trial
            : "Saved: \(selected.binding.displayString). Restore Accessibility permission above before trying it. " + trial
    }
}
