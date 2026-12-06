import XCTest
@testable import MousePlus

private final class FakeReader: TrackpadPreferenceReading, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any]
    private var asked: [String] = []

    init(_ values: [String: Any] = [:]) { self.values = values }

    static func id(_ key: String, _ domain: String) -> String { "\(domain)|\(key)" }

    func set(_ key: String, _ domain: String, _ value: Any?) {
        lock.lock(); defer { lock.unlock() }
        values[Self.id(key, domain)] = value
    }

    var requests: [String] { lock.lock(); defer { lock.unlock() }; return asked }

    func value(forKey key: String, inDomain domain: String) -> Any? {
        lock.lock(); defer { lock.unlock() }
        asked.append(Self.id(key, domain))
        return values[Self.id(key, domain)]
    }
}

final class TrackpadSystemSettingsTests: XCTestCase {
    private let builtIn = TrackpadSystemSettings.domains[0]
    private let magic = TrackpadSystemSettings.domains[1]

    private func conflicts(_ key: String, _ domain: String, _ value: Any) -> TrackpadSettingsConflicts {
        TrackpadSystemSettings.conflicts(reader: FakeReader([FakeReader.id(key, domain): value]))
    }

    func testEachSettingOnFromEitherDomainAlone() {
        for domain in [builtIn, magic] {
            XCTAssertEqual(conflicts(TrackpadSystemSettings.lookUpKey, domain, 2),
                           TrackpadSettingsConflicts(lookUpByThreeFingerTap: true, threeFingerDrag: false, tapToClick: false))
            XCTAssertEqual(conflicts(TrackpadSystemSettings.dragKey, domain, 1),
                           TrackpadSettingsConflicts(lookUpByThreeFingerTap: false, threeFingerDrag: true, tapToClick: false))
            XCTAssertEqual(conflicts(TrackpadSystemSettings.tapToClickKey, domain, 1),
                           TrackpadSettingsConflicts(lookUpByThreeFingerTap: false, threeFingerDrag: false, tapToClick: true))
        }
    }

    func testMissingKeysReadAsOff() {
        let off = TrackpadSettingsConflicts(lookUpByThreeFingerTap: false, threeFingerDrag: false, tapToClick: false)
        XCTAssertEqual(TrackpadSystemSettings.conflicts(reader: FakeReader()), off)
    }

    func testZeroValuesAreOff() {
        let off = TrackpadSettingsConflicts(lookUpByThreeFingerTap: false, threeFingerDrag: false, tapToClick: false)
        for key in [TrackpadSystemSettings.lookUpKey, TrackpadSystemSettings.dragKey, TrackpadSystemSettings.tapToClickKey] {
            XCTAssertEqual(conflicts(key, builtIn, 0), off)
            XCTAssertEqual(conflicts(key, magic, NSNumber(value: 0)), off)
        }
    }

    func testBoolAndNSNumberValues() {
        XCTAssertTrue(conflicts(TrackpadSystemSettings.tapToClickKey, builtIn, true).tapToClick)
        XCTAssertFalse(conflicts(TrackpadSystemSettings.tapToClickKey, builtIn, false).tapToClick)
        XCTAssertTrue(conflicts(TrackpadSystemSettings.dragKey, magic, NSNumber(value: true)).threeFingerDrag)
        XCTAssertTrue(conflicts(TrackpadSystemSettings.lookUpKey, magic, NSNumber(value: 2)).lookUpByThreeFingerTap)
        XCTAssertFalse(conflicts(TrackpadSystemSettings.lookUpKey, magic, NSNumber(value: 0)).lookUpByThreeFingerTap)
    }

    func testOnInOneDomainOffInOtherIsOn() {
        let reader = FakeReader([
            FakeReader.id(TrackpadSystemSettings.dragKey, builtIn): 0,
            FakeReader.id(TrackpadSystemSettings.dragKey, magic): 1,
        ])
        XCTAssertTrue(TrackpadSystemSettings.conflicts(reader: reader).threeFingerDrag)
    }

    func testNothingIsCachedBetweenCalls() {
        let reader = FakeReader()
        XCTAssertFalse(TrackpadSystemSettings.conflicts(reader: reader).tapToClick)
        reader.set(TrackpadSystemSettings.tapToClickKey, builtIn, 1)
        XCTAssertTrue(TrackpadSystemSettings.conflicts(reader: reader).tapToClick)
        reader.set(TrackpadSystemSettings.tapToClickKey, builtIn, 0)
        XCTAssertFalse(TrackpadSystemSettings.conflicts(reader: reader).tapToClick)
    }

    func testReaderAskedOnlyForDocumentedKeysAndDomains() {
        let reader = FakeReader()
        _ = TrackpadSystemSettings.conflicts(reader: reader)
        let allowed = Set(
            [TrackpadSystemSettings.lookUpKey, TrackpadSystemSettings.dragKey, TrackpadSystemSettings.tapToClickKey]
                .flatMap { key in TrackpadSystemSettings.domains.map { FakeReader.id(key, $0) } }
        )
        XCTAssertFalse(reader.requests.isEmpty)
        XCTAssertTrue(Set(reader.requests).isSubset(of: allowed))
        XCTAssertEqual(TrackpadSystemSettings.domains,
                       ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"])
    }

    func testRealReaderDoesNotCrash() {
        _ = TrackpadSystemSettings.conflicts()
    }
}
