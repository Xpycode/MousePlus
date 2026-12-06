import Foundation
import CoreFoundation

/// Which macOS trackpad settings can collide with a three-finger tap trigger.
struct TrackpadSettingsConflicts: Equatable, Sendable {
    var lookUpByThreeFingerTap: Bool
    var threeFingerDrag: Bool
    var tapToClick: Bool
}

protocol TrackpadPreferenceReading: Sendable {
    func value(forKey key: String, inDomain domain: String) -> Any?
}

/// Reads live system preferences. No caching and no writes.
struct SystemTrackpadPreferenceReader: TrackpadPreferenceReading {
    func value(forKey key: String, inDomain domain: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }
}

enum TrackpadSystemSettings {
    static let domains: [String] = [
        "com.apple.AppleMultitouchTrackpad",
        "com.apple.driver.AppleBluetoothMultitouch.trackpad",
    ]
    static let lookUpKey = "TrackpadThreeFingerTapGesture"
    static let dragKey = "TrackpadThreeFingerDrag"
    static let tapToClickKey = "Clicking"

    static func conflicts(
        reader: any TrackpadPreferenceReading = SystemTrackpadPreferenceReader()
    ) -> TrackpadSettingsConflicts {
        TrackpadSettingsConflicts(
            lookUpByThreeFingerTap: isOn(lookUpKey, reader),
            threeFingerDrag: isOn(dragKey, reader),
            tapToClick: isOn(tapToClickKey, reader)
        )
    }

    private static func isOn(_ key: String, _ reader: any TrackpadPreferenceReading) -> Bool {
        domains.contains { domain in
            guard let value = reader.value(forKey: key, inDomain: domain) else { return false }
            if let number = value as? NSNumber { return number.doubleValue != 0 }
            if let flag = value as? Bool { return flag }
            return false
        }
    }
}
