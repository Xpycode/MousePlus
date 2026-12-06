import Foundation

enum HUDInvocationOwnershipEffect: Equatable {
    case show
    case replace
    case dismiss
    case updateSelection
    case commitRelease
    case ignore
}

/// Pure event-ownership boundary for two independently configured HUD routes.
/// Presentation can outlive a consumed Hold-release (for an expanded branch),
/// while only the exact current physical source may own the next release.
struct HUDInvocationOwnership: Equatable {
    private(set) var visibleRoute: HUDInvocationRoute?
    private(set) var presentationMode: TriggerMode?
    private(set) var releaseOwner: TriggerSource?

    mutating func handle(_ event: TriggerEvent) -> HUDInvocationOwnershipEffect {
        switch event {
        case .down(let source, let mode, _):
            guard let visibleRoute else {
                begin(source: source, mode: mode)
                return .show
            }
            if visibleRoute != source.route {
                begin(source: source, mode: mode)
                return .replace
            }
            if mode == .tapToggle {
                close()
                return .dismiss
            }
            // Preserve the visible same-route layout while arming this exact
            // physical source for its established Hold-release behavior.
            presentationMode = mode
            releaseOwner = source
            return .ignore

        case .moved(let source, let mode, _):
            return mode == .holdRelease && releaseOwner == source
                ? .updateSelection : .ignore

        case .up(let source, let mode, _):
            guard mode == .holdRelease, releaseOwner == source else { return .ignore }
            releaseOwner = nil
            return .commitRelease

        case .cancel(let source):
            guard releaseOwner == source else { return .ignore }
            close()
            return .dismiss
        }
    }

    mutating func close() {
        visibleRoute = nil
        presentationMode = nil
        releaseOwner = nil
    }

    private mutating func begin(source: TriggerSource, mode: TriggerMode) {
        visibleRoute = source.route
        presentationMode = mode
        releaseOwner = mode == .holdRelease ? source : nil
    }
}
