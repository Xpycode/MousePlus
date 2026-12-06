import XCTest
@testable import MousePlus

final class TriggersConfigTrackpadCodingTests: XCTestCase {

    /// Mirrors the TriggersConfig decoding of builds that predate the trackpad flag.
    private struct OldTriggersConfig: Decodable {
        var keyboard: TriggerBinding
        var mouseButton: TriggerBinding
        var globalHUDShortcut: TriggerBinding
        var openSettings: TriggerBinding

        private enum CodingKeys: String, CodingKey {
            case keyboard, mouseButton, globalHUDShortcut, openSettings
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            keyboard = try c.decodeIfPresent(TriggerBinding.self, forKey: .keyboard) ?? .none
            mouseButton = try c.decodeIfPresent(TriggerBinding.self, forKey: .mouseButton) ?? .none
            globalHUDShortcut = (try? c.decode(TriggerBinding.self, forKey: .globalHUDShortcut)) ?? .none
            openSettings = try c.decodeIfPresent(TriggerBinding.self, forKey: .openSettings)
                ?? TriggersConfig.defaultOpenSettings
        }
    }

    private func sampleConfig(flag: Bool) -> TriggersConfig {
        TriggersConfig(
            keyboard: .keyboard(keyCode: 49, modifiers: 1 << 19, mode: .holdRelease),
            mouseButton: .mouseButton(buttonNumber: 3, mode: .holdRelease),
            globalHUDShortcut: .keyboard(keyCode: 40, modifiers: 1 << 20, mode: .holdRelease),
            openSettings: TriggersConfig.defaultOpenSettings,
            trackpadThreeFingerTap: flag
        )
    }

    private func jsonObject(_ config: TriggersConfig) throws -> [String: Any] {
        let data = try JSONEncoder().encode(config)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testMissingKeyDecodesToOff() throws {
        let data = Data("{}".utf8)
        let decoded = try JSONDecoder().decode(TriggersConfig.self, from: data)
        XCTAssertFalse(decoded.trackpadThreeFingerTap)
    }

    func testDefaultIsOff() {
        XCTAssertFalse(TriggersConfig.default.trackpadThreeFingerTap)
    }

    func testRoundTripOnAndOff() throws {
        for flag in [true, false] {
            let original = sampleConfig(flag: flag)
            let data = try JSONEncoder().encode(original)
            let decoded = try JSONDecoder().decode(TriggersConfig.self, from: data)
            XCTAssertEqual(decoded, original)
            XCTAssertEqual(decoded.trackpadThreeFingerTap, flag)
        }
    }

    func testExistingFourKeysEncodeIdenticallyRegardlessOfFlag() throws {
        let on = try jsonObject(sampleConfig(flag: true))
        let off = try jsonObject(sampleConfig(flag: false))
        let oldKeys = ["keyboard", "mouseButton", "globalHUDShortcut", "openSettings"]

        XCTAssertEqual(Set(on.keys), Set(oldKeys + ["trackpadThreeFingerTap"]))
        for key in oldKeys {
            let a = try XCTUnwrap(on[key])
            let b = try XCTUnwrap(off[key])
            XCTAssertTrue(NSDictionary(dictionary: [key: a]).isEqual(to: [key: b]),
                          "value for \(key) changed with the flag")
        }
        XCTAssertEqual(on["trackpadThreeFingerTap"] as? Bool, true)
        XCTAssertEqual(off["trackpadThreeFingerTap"] as? Bool, false)

        // The four keys also decode back to the original bindings.
        let config = sampleConfig(flag: true)
        let decoded = try JSONDecoder().decode(TriggersConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.keyboard, config.keyboard)
        XCTAssertEqual(decoded.mouseButton, config.mouseButton)
        XCTAssertEqual(decoded.globalHUDShortcut, config.globalHUDShortcut)
        XCTAssertEqual(decoded.openSettings, config.openSettings)
    }

    func testOldDecoderIgnoresNewKey() throws {
        let config = sampleConfig(flag: true)
        let data = try JSONEncoder().encode(config)
        let old = try JSONDecoder().decode(OldTriggersConfig.self, from: data)
        XCTAssertEqual(old.keyboard, config.keyboard)
        XCTAssertEqual(old.mouseButton, config.mouseButton)
        XCTAssertEqual(old.globalHUDShortcut, config.globalHUDShortcut)
        XCTAssertEqual(old.openSettings, config.openSettings)
    }
}
