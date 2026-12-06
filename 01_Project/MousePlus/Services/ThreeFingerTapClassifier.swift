import Foundation

/// Decides whether a stream of trackpad contact frames is a three-finger tap.
/// Holds only what the current touch sequence needs and clears it when the sequence closes.
struct ThreeFingerTapClassifier {
    struct Contact: Equatable, Sendable {
        let id: Int
        let x: Double, y: Double
        let xMM: Double?, yMM: Double?
        let isDown: Bool
    }

    static let requiredFingerCount = 3
    static let maxDuration: TimeInterval = 0.30
    static let maxTravelMM: Double = 4.0
    static let maxTravelNormalized: Double = 0.04
    static let idleCloseInterval: TimeInterval = 0.4

    private var start: TimeInterval?
    private var last: TimeInterval = 0
    private var peakFingers = 0
    private var origins: [Int: Contact] = [:]
    private var travelNormalized = 0.0
    private var travelMM = 0.0
    private var millimetresComplete = true
    private var clicked = false

    var isTracking: Bool { start != nil }

    /// Feed one frame; returns true exactly when this frame completes a tap.
    mutating func feed(time: TimeInterval, contacts: [Contact]) -> Bool {
        let downCount = contacts.reduce(0) { $0 + ($1.isDown ? 1 : 0) }
        if start == nil {
            guard downCount > 0 else { return false }
            begin(at: time)
        }
        last = time
        for c in contacts {
            guard let origin = origins[c.id] else {
                if c.isDown { origins[c.id] = c }
                continue
            }
            travelNormalized = max(travelNormalized, hypot(c.x - origin.x, c.y - origin.y))
            if let x = c.xMM, let y = c.yMM, let ox = origin.xMM, let oy = origin.yMM {
                travelMM = max(travelMM, hypot(x - ox, y - oy))
            } else {
                millimetresComplete = false
            }
        }
        peakFingers = max(peakFingers, downCount)
        if downCount == 0 { return close(end: time) }
        return false
    }

    /// A physical click (mouse-down) during the sequence disqualifies it.
    mutating func noteClick() {
        if start != nil { clicked = true }
    }

    /// Closes a sequence whose final all-up frame never arrived.
    mutating func closeIfIdle(now: TimeInterval) -> Bool {
        guard start != nil, now - last > Self.idleCloseInterval else { return false }
        return close(end: last)
    }

    mutating func reset() {
        start = nil
        last = 0
        peakFingers = 0
        origins = [:]
        travelNormalized = 0
        travelMM = 0
        millimetresComplete = true
        clicked = false
    }

    private mutating func begin(at time: TimeInterval) {
        reset()
        start = time
    }

    private mutating func close(end: TimeInterval) -> Bool {
        guard let s = start else { return false }
        let stayedPut = millimetresComplete
            ? travelMM <= Self.maxTravelMM
            : travelNormalized <= Self.maxTravelNormalized
        let isTap = peakFingers == Self.requiredFingerCount
            && end - s <= Self.maxDuration
            && stayedPut
            && !clicked
        reset()
        return isTap
    }
}
