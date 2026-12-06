import Foundation
import os

/// Per-day counts of rings opened by the three-finger trackpad tap and of those
/// closed without an action. Counts only; nothing about the pointer or apps.
@MainActor
final class TrackpadTriggerTally {
    struct Counts: Equatable {
        var opened: Int = 0
        var closedWithoutAction: Int = 0
    }

    static let defaultsKey = "TrackpadTriggerTally.daily"
    static let retentionDays = 30
    static let shared = TrackpadTriggerTally()

    nonisolated private static let logger = Logger(subsystem: "com.xpycode.MousePlus", category: "TrackpadTally")

    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: Calendar
    private let logSink: (String) -> Void

    init(
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current,
        logSink: @escaping (String) -> Void = { line in
            // Default level (not .info/.debug) so lines persist without log configuration.
            TrackpadTriggerTally.logger.notice("\(line, privacy: .public)")
        }
    ) {
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        self.logSink = logSink
    }

    func recordOpened() {
        record { $0.opened += 1 }
    }

    func recordClosedWithoutAction() {
        record { $0.closedWithoutAction += 1 }
    }

    func counts(on day: Date) -> Counts {
        let stored = load()[dayKey(for: day)]
        return Counts(opened: stored?["opened"] ?? 0,
                      closedWithoutAction: stored?["closedWithoutAction"] ?? 0)
    }

    private func record(_ mutate: (inout Counts) -> Void) {
        let today = now()
        let key = dayKey(for: today)
        var all = load()
        var counts = Counts(opened: all[key]?["opened"] ?? 0,
                            closedWithoutAction: all[key]?["closedWithoutAction"] ?? 0)
        mutate(&counts)
        all[key] = ["opened": counts.opened, "closedWithoutAction": counts.closedWithoutAction]
        prune(&all, today: today)
        defaults.set(all, forKey: Self.defaultsKey)
        logSink("trackpad tally day=\(key) opened=\(counts.opened) closedWithoutAction=\(counts.closedWithoutAction)")
    }

    private func load() -> [String: [String: Int]] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: [String: Int]] ?? [:]
    }

    private func prune(_ all: inout [String: [String: Int]], today: Date) {
        guard let cutoff = calendar.date(byAdding: .day, value: -Self.retentionDays,
                                         to: calendar.startOfDay(for: today)) else { return }
        let cutoffKey = dayKey(for: cutoff)
        // yyyy-MM-dd keys sort chronologically as strings.
        all = all.filter { $0.key >= cutoffKey }
    }

    private func dayKey(for date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
