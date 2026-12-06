import XCTest
@testable import MousePlus

@MainActor
final class TrackpadTriggerTallyTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar: Calendar!
    private var current = Date()
    private var lines: [String] = []

    override func setUp() {
        super.setUp()
        suiteName = "TrackpadTriggerTallyTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        calendar = cal
        current = date(2026, 12, 6, hour: 12)
        lines = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func makeTally() -> TrackpadTriggerTally {
        TrackpadTriggerTally(defaults: defaults, now: { [unowned self] in current },
                             calendar: calendar, logSink: { [unowned self] in lines.append($0) })
    }

    func testCountsAccumulatePerDay() {
        let tally = makeTally()
        tally.recordOpened()
        tally.recordOpened()
        tally.recordClosedWithoutAction()
        XCTAssertEqual(tally.counts(on: current),
                       TrackpadTriggerTally.Counts(opened: 2, closedWithoutAction: 1))
    }

    func testNewDayStartsAtZeroAndKeepsPreviousDay() {
        let tally = makeTally()
        tally.recordOpened()
        let first = current
        current = date(2026, 12, 7)
        XCTAssertEqual(tally.counts(on: current), TrackpadTriggerTally.Counts())
        tally.recordOpened()
        XCTAssertEqual(tally.counts(on: current).opened, 1)
        XCTAssertEqual(tally.counts(on: first).opened, 1)
    }

    func testDaysOlderThanThirtyArePruned() {
        let tally = makeTally()
        let old = current
        tally.recordOpened()
        current = date(2027, 1, 5) // 30 days later: still kept
        tally.recordOpened()
        XCTAssertEqual(tally.counts(on: old).opened, 1)
        current = date(2027, 1, 6) // 31 days later: pruned
        tally.recordOpened()
        XCTAssertEqual(tally.counts(on: old), TrackpadTriggerTally.Counts())
        XCTAssertEqual(tally.counts(on: date(2027, 1, 5)).opened, 1)
    }

    func testOneCountsOnlyLogLinePerRecord() {
        let tally = makeTally()
        tally.recordOpened()
        tally.recordOpened()
        tally.recordClosedWithoutAction()
        XCTAssertEqual(lines, [
            "trackpad tally day=2026-12-06 opened=1 closedWithoutAction=0",
            "trackpad tally day=2026-12-06 opened=2 closedWithoutAction=0",
            "trackpad tally day=2026-12-06 opened=2 closedWithoutAction=1",
        ])
    }

    func testFreshInstanceReadsPersistedCounts() {
        let first = makeTally()
        first.recordOpened()
        first.recordClosedWithoutAction()
        let second = makeTally()
        XCTAssertEqual(second.counts(on: current),
                       TrackpadTriggerTally.Counts(opened: 1, closedWithoutAction: 1))
    }
}
