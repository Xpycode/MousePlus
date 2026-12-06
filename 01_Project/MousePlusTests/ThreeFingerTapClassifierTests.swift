import XCTest
@testable import MousePlus

final class ThreeFingerTapClassifierTests: XCTestCase {
    typealias Contact = ThreeFingerTapClassifier.Contact

    private func c(_ id: Int, _ x: Double, _ y: Double, down: Bool = true) -> Contact {
        Contact(id: id, x: x, y: y, xMM: x * 160, yMM: y * 100, isDown: down)
    }

    private var three: [Contact] { [c(1, 0.3, 0.5), c(2, 0.5, 0.55), c(3, 0.7, 0.5)] }

    /// Runs frames through a fresh classifier; returns the number of taps reported.
    private func taps(_ frames: [(Double, [Contact])], clickAfterFrame: Int? = nil,
                      idleCloseAt: Double? = nil) -> Int {
        var classifier = ThreeFingerTapClassifier()
        var count = 0
        for (i, f) in frames.enumerated() {
            if classifier.feed(time: f.0, contacts: f.1) { count += 1 }
            if i == clickAfterFrame { classifier.noteClick() }
        }
        if let now = idleCloseAt, classifier.closeIfIdle(now: now) { count += 1 }
        return count
    }

    func testCleanThreeFingerTap() {
        XCTAssertEqual(taps([(0.00, three), (0.05, three), (0.10, three), (0.12, [])]), 1)
    }

    func testStaggeredLandingAndLifting() {
        let t = three
        XCTAssertEqual(taps([
            (0.00, [t[0]]), (0.02, [t[0], t[1]]), (0.04, t), (0.10, t),
            (0.12, [t[1]]), (0.14, []),
        ]), 1)
    }

    func testThreeFingerSwipeIsNotATap() {
        XCTAssertEqual(taps([
            (0.00, three), (0.05, three.map { c($0.id, $0.x, $0.y + 0.15) }),
            (0.10, three.map { c($0.id, $0.x, $0.y + 0.30) }), (0.12, []),
        ]), 0)
    }

    func testRestLongerThanWindowIsNotATap() {
        XCTAssertEqual(taps([(0.00, three), (0.30, three), (0.60, three), (0.62, [])]), 0)
    }

    func testPhysicalClickIsNotATap() {
        XCTAssertEqual(taps([(0.00, three), (0.05, three), (0.10, three), (0.12, [])],
                            clickAfterFrame: 1), 0)
    }

    func testTwoFingerTapIsNotATap() {
        let t = three
        XCTAssertEqual(taps([(0.00, [t[0], t[1]]), (0.08, [t[0], t[1]]), (0.10, [])]), 0)
    }

    func testEndedContactsCarryFinalPosition() {
        XCTAssertEqual(taps([
            (0.00, three), (0.05, three),
            (0.10, three.map { c($0.id, $0.x + 0.2, $0.y, down: false) }),
        ]), 0)
    }

    func testMissingFinalFrameClosesByIdle() {
        let frames: [(Double, [Contact])] = [(0.00, three), (0.05, three), (0.10, three)]
        XCTAssertEqual(taps(frames, idleCloseAt: 0.40), 0, "not idle long enough yet")
        XCTAssertEqual(taps(frames, idleCloseAt: 0.55), 1)
    }

    func testIdleCloseOfNonTapReturnsFalse() {
        XCTAssertEqual(taps([(0.00, three), (0.30, three), (0.60, three)], idleCloseAt: 1.2), 0)
    }

    func testFourthFingerDisqualifies() {
        let four = three + [c(4, 0.5, 0.2)]
        XCTAssertEqual(taps([(0.00, three), (0.04, four), (0.08, three), (0.10, [])]), 0)
        XCTAssertEqual(taps([(0.00, four), (0.05, four), (0.10, [])]), 0)
    }

    func testTravelJustUnderAndOverFourMillimetres() {
        // x is scaled by 160 mm, so 3.9 mm = 0.024375 and 4.1 mm = 0.025625 normalized.
        func moved(_ mm: Double) -> [(Double, [Contact])] {
            [(0.00, three), (0.05, three.map { c($0.id, $0.x + mm / 160, $0.y) }), (0.10, [])]
        }
        XCTAssertEqual(taps(moved(3.9)), 1)
        XCTAssertEqual(taps(moved(4.1)), 0)
    }

    func testNormalizedFallbackWhenMillimetresMissing() {
        func noMM(_ dx: Double) -> [Contact] {
            three.map { Contact(id: $0.id, x: $0.x + dx, y: $0.y, xMM: nil, yMM: nil, isDown: true) }
        }
        let base = noMM(0)
        XCTAssertEqual(taps([(0.00, base), (0.05, noMM(0.03)), (0.10, [])]), 1)
        XCTAssertEqual(taps([(0.00, base), (0.05, noMM(0.05)), (0.10, [])]), 0)
    }

    func testTwoBackToBackTapsReportTwo() {
        XCTAssertEqual(taps([
            (0.00, three), (0.05, three), (0.10, []),
            (0.20, three), (0.25, three), (0.30, []),
        ]), 2)
    }

    func testAtMostOneTapPerSequence() {
        var classifier = ThreeFingerTapClassifier()
        XCTAssertFalse(classifier.feed(time: 0, contacts: three))
        XCTAssertTrue(classifier.feed(time: 0.05, contacts: []))
        XCTAssertFalse(classifier.feed(time: 0.06, contacts: []))
        XCTAssertFalse(classifier.isTracking)
    }

    func testClickWhileIdleDoesNotPoisonNextSequence() {
        var classifier = ThreeFingerTapClassifier()
        classifier.noteClick()
        XCTAssertFalse(classifier.feed(time: 0, contacts: three))
        XCTAssertTrue(classifier.feed(time: 0.05, contacts: []))
    }
}
