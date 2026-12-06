import XCTest
@testable import MousePlus

final class TrackpadTriggerSettingsTests: XCTestCase {
    private let allConflicts = TrackpadSettingsConflicts(
        lookUpByThreeFingerTap: true, threeFingerDrag: true, tapToClick: true
    )
    private let noConflicts = TrackpadSettingsConflicts(
        lookUpByThreeFingerTap: false, threeFingerDrag: false, tapToClick: false
    )

    func testBoxOffShowsNoWarningsEvenWithEveryProblem() {
        let p = TrackpadTriggerSettingsPresentation(
            isEnabled: false, conflicts: allConflicts, state: .couldNotStart
        )
        XCTAssertTrue(p.warnings.isEmpty)
    }

    func testLookUpConflictNamesTheSystemSetting() {
        let p = TrackpadTriggerSettingsPresentation(
            isEnabled: true,
            conflicts: TrackpadSettingsConflicts(lookUpByThreeFingerTap: true, threeFingerDrag: false, tapToClick: false),
            state: .running
        )
        XCTAssertEqual(p.warnings, [.lookUpConflict])
        XCTAssertTrue(p.warnings[0].text.contains("Look up & data detectors"))
    }

    func testThreeFingerDragShowsUntestedNote() {
        let p = TrackpadTriggerSettingsPresentation(
            isEnabled: true,
            conflicts: TrackpadSettingsConflicts(lookUpByThreeFingerTap: false, threeFingerDrag: true, tapToClick: false),
            state: .running
        )
        XCTAssertEqual(p.warnings, [.threeFingerDrag])
        XCTAssertTrue(p.warnings[0].text.contains("untested"))
    }

    func testCouldNotStartDoesNotNameAPermission() {
        let p = TrackpadTriggerSettingsPresentation(isEnabled: true, conflicts: noConflicts, state: .couldNotStart)
        XCTAssertEqual(p.warnings, [.couldNotStart])
        let text = p.warnings[0].text
        XCTAssertFalse(text.contains("Accessibility"))
        XCTAssertFalse(text.contains("Input Monitoring"))
        XCTAssertTrue(text.contains("could not be started"))
    }

    func testCleanRunningStateShowsNoWarnings() {
        let p = TrackpadTriggerSettingsPresentation(isEnabled: true, conflicts: noConflicts, state: .running)
        XCTAssertTrue(p.warnings.isEmpty)
    }

    func testTapToClickAloneShowsNoWarning() {
        let p = TrackpadTriggerSettingsPresentation(
            isEnabled: true,
            conflicts: TrackpadSettingsConflicts(lookUpByThreeFingerTap: false, threeFingerDrag: false, tapToClick: true),
            state: .running
        )
        XCTAssertTrue(p.warnings.isEmpty)
    }

    func testAllWarningsAppearTogetherInOrder() {
        let p = TrackpadTriggerSettingsPresentation(isEnabled: true, conflicts: allConflicts, state: .couldNotStart)
        XCTAssertEqual(p.warnings, [.lookUpConflict, .threeFingerDrag, .couldNotStart])
    }

    func testCaptionMentionsTrackpad() {
        XCTAssertTrue(TrackpadTriggerSettingsPresentation.caption.contains("Trackpad"))
    }
}
