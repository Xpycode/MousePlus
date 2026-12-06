// Three-finger tap spike. Throwaway, test only, NOT part of the app.
//
// Question: can a three-finger trackpad tap be detected system-wide, and by which route?
//   Route A (public):  listen-only CGEventTap for gesture events (raw type 29), touches read
//                      through NSEvent(cgEvent:).touches(matching:in:).
//   Route B (private): MultitouchSupport.framework contact-frame callback, loaded with dlopen.
//
// Safety: listen-only, never consumes or posts an event, never asks for a permission unless
// --allow-prompt is passed, always ends by itself (time limit plus a watchdog).
// Privacy: records finger counts, durations and movement only. No pointer position, no keys.

import AppKit
import CoreGraphics
import Darwin

// MARK: - Options

struct Options {
    var seconds: Double = 60
    var guided = false
    var routeA = true
    var routeB = true
    var out: String?
    var maxDuration = 0.30   // s, first finger down to last finger up
    var maxMoveMM = 4.0      // largest travel of any finger
    var maxMoveNorm = 0.04   // used only when millimetres are unavailable
    var verbose = false
    var speak = false
    var allowPrompt = false
    var selfTest = false
}

let usage = """
usage: tapspike [--guided | --seconds N] [--route a|b|both] [--out FILE.jsonl]
                [--max-duration S] [--max-move-mm MM] [--speak] [--verbose]
                [--allow-prompt] [--self-test]

  --guided         labelled phases (taps, swipes, scroll, clicks, normal use), about 2 minutes
  --seconds N      free run for N seconds (default 60, at most 600)
  --route          which route(s) to listen on (default both)
  --speak          announce each phase aloud (useful when a swipe hides the terminal)
  --verbose        print every Route A event type as it arrives
  --allow-prompt   let macOS show its Input Monitoring prompt if access is missing
  --self-test      run the classifier on synthetic data; touches no input device
"""

func parseOptions() -> Options {
    var o = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    func value(_ flag: String) -> String {
        guard !args.isEmpty else { fputs("missing value for \(flag)\n\(usage)\n", stderr); exit(2) }
        return args.removeFirst()
    }
    while !args.isEmpty {
        let a = args.removeFirst()
        switch a {
        case "--guided": o.guided = true
        case "--seconds": o.seconds = min(600, max(1, Double(value(a)) ?? 60))
        case "--route":
            switch value(a).lowercased() {
            case "a": o.routeA = true; o.routeB = false
            case "b": o.routeA = false; o.routeB = true
            default: o.routeA = true; o.routeB = true
            }
        case "--out": o.out = value(a)
        case "--max-duration": o.maxDuration = Double(value(a)) ?? o.maxDuration
        case "--max-move-mm": o.maxMoveMM = Double(value(a)) ?? o.maxMoveMM
        case "--speak": o.speak = true
        case "--verbose": o.verbose = true
        case "--allow-prompt": o.allowPrompt = true
        case "--self-test": o.selfTest = true
        case "-h", "--help": print(usage); exit(0)
        default: fputs("unknown argument \(a)\n\(usage)\n", stderr); exit(2)
        }
    }
    return o
}

var options = parseOptions()

// MARK: - Sequence tracking (shared by both routes)

/// One finger in one frame. Millimetres are optional because not every route reports them.
struct Contact {
    let id: Int
    let x: Double
    let y: Double
    let xMM: Double?
    let yMM: Double?
    let down: Bool
}

/// Everything between the first finger landing and the last finger lifting.
struct SequenceResult {
    let route: String
    let phase: String
    let start: Double
    let duration: Double
    let maxFingers: Int
    let landSpread: Double   // first finger down until the highest finger count was reached
    let moveNorm: Double
    let moveMM: Double?
    let frames: Int
    let click: Bool          // a mouse-down arrived during the sequence (physical click)
    let closedBy: String     // "lift" or "idle"
    let verdict: String      // "tap1", "tap2", "tap3", … or "other"

    var json: [String: Any] {
        var d: [String: Any] = [
            "type": "seq", "route": route, "phase": phase, "start": round3(start),
            "dur": round3(duration), "maxFingers": maxFingers, "landSpread": round3(landSpread),
            "moveNorm": round3(moveNorm), "frames": frames, "click": click,
            "closedBy": closedBy, "verdict": verdict,
        ]
        if let moveMM { d["moveMM"] = round3(moveMM) }
        return d
    }
}

func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

final class SequenceTracker {
    let route: String
    var maxDuration: Double
    var maxMoveMM: Double
    var maxMoveNorm: Double
    var currentPhase: () -> String = { "free" }
    var onClose: (SequenceResult) -> Void = { _ in }

    private var start: Double?
    private var last = 0.0
    private var phase = ""
    private var maxFingers = 0
    private var reachedMax = 0.0
    private var first: [Int: Contact] = [:]
    private var moveNorm = 0.0
    private var moveMM: Double?
    private var frames = 0
    private var click = false

    init(route: String, options: Options) {
        self.route = route
        maxDuration = options.maxDuration
        maxMoveMM = options.maxMoveMM
        maxMoveNorm = options.maxMoveNorm
    }

    var isOpen: Bool { start != nil }

    func feed(t: Double, contacts: [Contact]) {
        let down = contacts.filter(\.down)
        if start == nil {
            guard !down.isEmpty else { return }
            start = t; phase = currentPhase(); maxFingers = 0; reachedMax = t
            first = [:]; moveNorm = 0; moveMM = nil; frames = 0; click = false
        }
        frames += 1
        last = t
        for c in contacts {
            guard let origin = first[c.id] else {
                if c.down { first[c.id] = c }
                continue
            }
            moveNorm = max(moveNorm, hypot(c.x - origin.x, c.y - origin.y))
            if let x = c.xMM, let y = c.yMM, let ox = origin.xMM, let oy = origin.yMM {
                moveMM = max(moveMM ?? 0, hypot(x - ox, y - oy))
            }
        }
        if down.count > maxFingers { maxFingers = down.count; reachedMax = t }
        if down.isEmpty { close(end: t, by: "lift") }
    }

    func noteClick() { if start != nil { click = true } }

    /// Closes a sequence whose final "all fingers up" frame never arrived.
    func closeIfIdle(now: Double, idle: Double = 0.4) {
        if start != nil, now - last > idle { close(end: last, by: "idle") }
    }

    func flush() { if start != nil { close(end: last, by: "idle") } }

    private func close(end: Double, by: String) {
        guard let s = start else { return }
        start = nil
        let duration = end - s
        let stayedPut = moveMM.map { $0 <= maxMoveMM } ?? (moveNorm <= maxMoveNorm)
        let isTap = duration <= maxDuration && stayedPut && !click
        onClose(SequenceResult(
            route: route, phase: phase, start: s, duration: duration, maxFingers: maxFingers,
            landSpread: reachedMax - s, moveNorm: moveNorm, moveMM: moveMM, frames: frames,
            click: click, closedBy: by, verdict: isTap ? "tap\(maxFingers)" : "other"))
    }
}

// MARK: - Self-test (synthetic data, no devices)

func runSelfTest() -> Never {
    var failures = 0
    func scenario(_ name: String, expect: String, _ frames: [(Double, [Contact])], click: Bool = false) {
        let tracker = SequenceTracker(route: "T", options: Options())
        var got: SequenceResult?
        tracker.onClose = { got = $0 }
        for (i, f) in frames.enumerated() {
            tracker.feed(t: f.0, contacts: f.1)
            if click, i == 1 { tracker.noteClick() }
        }
        tracker.flush()
        let ok = got?.verdict == expect
        if !ok { failures += 1 }
        print("\(ok ? "ok  " : "FAIL") \(name): expected \(expect), got \(got?.verdict ?? "nothing")")
    }
    func c(_ id: Int, _ x: Double, _ y: Double, down: Bool = true) -> Contact {
        Contact(id: id, x: x, y: y, xMM: x * 160, yMM: y * 100, down: down)
    }
    let three = [c(1, 0.3, 0.5), c(2, 0.5, 0.55), c(3, 0.7, 0.5)]
    scenario("clean three-finger tap", expect: "tap3", [
        (0.00, three), (0.05, three), (0.10, three), (0.12, []),
    ])
    scenario("staggered landing and lifting", expect: "tap3", [
        (0.00, [three[0]]), (0.02, [three[0], three[1]]), (0.04, three), (0.10, three),
        (0.12, [three[1]]), (0.14, []),
    ])
    scenario("three-finger swipe", expect: "other", [
        (0.00, three), (0.05, three.map { c($0.id, $0.x, $0.y + 0.15) }),
        (0.10, three.map { c($0.id, $0.x, $0.y + 0.30) }), (0.12, []),
    ])
    scenario("three fingers resting too long", expect: "other", [
        (0.00, three), (0.30, three), (0.60, three), (0.62, []),
    ])
    scenario("three-finger physical click", expect: "other", [
        (0.00, three), (0.05, three), (0.10, three), (0.12, []),
    ], click: true)
    scenario("two-finger tap is not three", expect: "tap2", [
        (0.00, [three[0], three[1]]), (0.08, [three[0], three[1]]), (0.10, []),
    ])
    scenario("ended touches carry the final position", expect: "other", [
        (0.00, three), (0.05, three),
        (0.10, three.map { c($0.id, $0.x + 0.2, $0.y, down: false) }),
    ])
    scenario("missing final frame closes by idle", expect: "tap3", [
        (0.00, three), (0.05, three), (0.10, three),
    ])
    print(failures == 0 ? "self-test passed" : "self-test FAILED (\(failures))")
    exit(failures == 0 ? 0 : 1)
}

if options.selfTest { runSelfTest() }

// MARK: - Shared run state (main thread only unless noted)

func now() -> Double { ProcessInfo.processInfo.systemUptime }

let runStart = now()
var currentPhase = "free"
var results: [SequenceResult] = []
var logHandle: FileHandle?

func logJSON(_ object: [String: Any]) {
    guard let logHandle,
          let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    else { return }
    logHandle.write(data)
    logHandle.write(Data("\n".utf8))
}

func say(_ text: String) {
    print(text)
    fflush(stdout)
}

func record(_ r: SequenceResult) {
    results.append(r)
    logJSON(r.json)
    let move = r.moveMM.map { String(format: "%5.1f mm", $0) } ?? String(format: "%5.3f nrm", r.moveNorm)
    say(String(format: "  [%@ %@] %d finger%@  %.3f s  move %@  landing %.3f s%@%@  -> %@",
               r.route, r.phase, r.maxFingers, r.maxFingers == 1 ? " " : "s", r.duration, move,
               r.landSpread, r.click ? "  CLICK" : "", r.closedBy == "idle" ? "  (idle close)" : "",
               r.verdict))
}

let trackerA = SequenceTracker(route: "A", options: options)
let trackerB = SequenceTracker(route: "B", options: options)
for tracker in [trackerA, trackerB] {
    tracker.currentPhase = { currentPhase }
    tracker.onClose = record
}

// MARK: - Route A: listen-only event tap for gesture events

let gestureType: UInt32 = 29
/// Gesture family plus mouse-downs (to tell a physical click from a tap). No keyboard events.
let wideMask: CGEventMask = [1, 3, 25, 18, 19, 20, 29, 30, 31, 32, 34]
    .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }
let narrowMask: CGEventMask = [1, 3, 25, 29]
    .reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1)) }

struct TapState {
    let name: String
    var port: CFMachPort?
    var mask = "none"
    var typeCounts: [UInt32: Int] = [:]
    var eventsWithTouches = 0
    var disabled = 0
}

var taps = [TapState(name: "session"), TapState(name: "hid")]
var chosenTap: Int?   // the first tap that delivers touches feeds the detector
var conversionFailures = 0
var touchIdentities: [(identity: NSObjectProtocol, id: Int)] = []
var nextTouchID = 1

func touchID(for identity: NSObjectProtocol) -> Int {
    if let hit = touchIdentities.first(where: { $0.identity.isEqual(identity) }) { return hit.id }
    if touchIdentities.count > 64 { touchIdentities.removeFirst(32) }
    nextTouchID += 1
    touchIdentities.append((identity, nextTouchID))
    return nextTouchID
}

func handleTapEvent(index: Int, type: CGEventType, event: CGEvent) {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        taps[index].disabled += 1
        say("  [A] \(taps[index].name) tap was disabled by the system (\(type.rawValue)); re-enabling (listen-only)")
        if let port = taps[index].port { CGEvent.tapEnable(tap: port, enable: true) }
        return
    }
    let raw = type.rawValue
    taps[index].typeCounts[raw, default: 0] += 1
    if raw == 1 || raw == 3 || raw == 25 {
        trackerA.noteClick()
        trackerB.noteClick()
        return
    }
    guard raw == gestureType else {
        if options.verbose { say("  [A \(taps[index].name)] event type \(raw)") }
        return
    }
    guard let nsEvent = NSEvent(cgEvent: event) else { conversionFailures += 1; return }
    let touches = nsEvent.touches(matching: .any, in: nil)
    if options.verbose {
        say("  [A \(taps[index].name)] gesture, \(touches.count) touch(es), phases \(touches.map { $0.phase.rawValue }.sorted())")
    }
    guard !touches.isEmpty else { return }
    taps[index].eventsWithTouches += 1
    if chosenTap == nil { chosenTap = index }
    guard chosenTap == index else { return }

    let activePhases: NSTouch.Phase = [.began, .moved, .stationary]
    let contacts = touches.map { touch -> Contact in
        let p = touch.normalizedPosition
        let size = touch.deviceSize   // points, 72 per inch
        let mm = 25.4 / 72.0
        return Contact(id: touchID(for: touch.identity), x: p.x, y: p.y,
                       xMM: size.width > 0 ? p.x * size.width * mm : nil,
                       yMM: size.height > 0 ? p.y * size.height * mm : nil,
                       down: !touch.phase.intersection(activePhases).isEmpty)
    }
    trackerA.feed(t: now(), contacts: contacts)
}

let tapCallback: CGEventTapCallBack = { _, type, event, refcon in
    let index = Int(bitPattern: refcon) - 1
    if index >= 0, index < taps.count { handleTapEvent(index: index, type: type, event: event) }
    return Unmanaged.passUnretained(event)
}

func startRouteA() -> [String: Any] {
    let listen = CGPreflightListenEventAccess()
    let trusted = AXIsProcessTrusted()
    var info: [String: Any] = ["inputMonitoring": listen, "accessibility": trusted]
    say("Route A  Input Monitoring: \(listen ? "granted" : "NOT granted")   Accessibility: \(trusted ? "granted" : "NOT granted")")
    guard listen || trusted || options.allowPrompt else {
        say("Route A  skipped: the app that runs this tool (your terminal) has neither permission.")
        say("         Grant it in System Settings > Privacy & Security > Input Monitoring, or pass --allow-prompt.")
        info["started"] = false
        return info
    }
    let locations: [CGEventTapLocation] = [.cgSessionEventTap, .cghidEventTap]
    for (i, location) in locations.enumerated() {
        for (label, mask) in [("wide", wideMask), ("narrow", narrowMask)] {
            guard let port = CGEvent.tapCreate(
                tap: location, place: .headInsertEventTap, options: .listenOnly,
                eventsOfInterest: mask, callback: tapCallback,
                userInfo: UnsafeMutableRawPointer(bitPattern: i + 1)) else { continue }
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            taps[i].port = port
            taps[i].mask = label
            break
        }
        say("Route A  \(taps[i].name) tap: \(taps[i].port == nil ? "could NOT be created" : "listening (\(taps[i].mask) mask)")")
    }
    info["started"] = taps.contains { $0.port != nil }
    return info
}

// MARK: - Route B: MultitouchSupport contact frames

typealias MTDeviceRef = UnsafeMutableRawPointer
typealias MTContactCallback = @convention(c) (MTDeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
typealias MTCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
typealias MTRegisterFn = @convention(c) (MTDeviceRef, MTContactCallback) -> Void
typealias MTStartFn = @convention(c) (MTDeviceRef, Int32) -> Int32
typealias MTStopFn = @convention(c) (MTDeviceRef) -> Int32

/// Community-documented MTTouch layout (96 bytes). Checked at run time, because it is private.
enum MTLayout {
    static let stride = 96
    static let pathIndex = 16, state = 20, normX = 32, normY = 36, mmX = 68, mmY = 72
    static let downStates: Set<Int32> = [3, 4]   // MakeTouch, Touching
}

nonisolated(unsafe) var mtDevices: [MTDeviceRef] = []   // written once before any callback
var mtFrames = 0
var mtFramesWithContacts = 0
var mtLayoutViolations = 0
var mtStatesSeen: [Int32: Int] = [:]
var mtMaxFingers = 0
var mtUnregister: MTRegisterFn?
var mtStop: MTStopFn?

let mtCallback: MTContactCallback = { device, data, count, _, _ in
    let t = ProcessInfo.processInfo.systemUptime
    let deviceIndex = device.flatMap { mtDevices.firstIndex(of: $0) } ?? 0
    var contacts: [Contact] = []
    var states: [Int32] = []
    var violations = 0
    if let data, count > 0, count <= 32 {
        for i in 0..<Int(count) {
            let base = i * MTLayout.stride
            let path = data.load(fromByteOffset: base + MTLayout.pathIndex, as: Int32.self)
            let state = data.load(fromByteOffset: base + MTLayout.state, as: Int32.self)
            let x = Double(data.load(fromByteOffset: base + MTLayout.normX, as: Float.self))
            let y = Double(data.load(fromByteOffset: base + MTLayout.normY, as: Float.self))
            let xMM = Double(data.load(fromByteOffset: base + MTLayout.mmX, as: Float.self))
            let yMM = Double(data.load(fromByteOffset: base + MTLayout.mmY, as: Float.self))
            let plausible = (0...7).contains(state) && (-0.2...1.2).contains(x) && (-0.2...1.2).contains(y)
                && xMM.isFinite && yMM.isFinite && abs(xMM) < 500 && abs(yMM) < 500
            if !plausible { violations += 1 }
            states.append(state)
            contacts.append(Contact(id: deviceIndex * 1000 + Int(path), x: x, y: y,
                                    xMM: plausible ? xMM : nil, yMM: plausible ? yMM : nil,
                                    down: MTLayout.downStates.contains(state)))
        }
    }
    let rawCount = Int(count)
    DispatchQueue.main.async {
        mtFrames += 1
        if rawCount > 0 { mtFramesWithContacts += 1 }
        mtMaxFingers = max(mtMaxFingers, rawCount)
        mtLayoutViolations += violations
        for s in states { mtStatesSeen[s, default: 0] += 1 }
        trackerB.feed(t: t, contacts: contacts)
    }
    return 0
}

func startRouteB() -> [String: Any] {
    let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
    guard let handle = dlopen(path, RTLD_NOW) else {
        say("Route B  MultitouchSupport could not be loaded: \(String(cString: dlerror()))")
        return ["started": false, "error": "dlopen"]
    }
    func symbol<T>(_ name: String, as _: T.Type) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
    }
    guard let createList = symbol("MTDeviceCreateList", as: MTCreateListFn.self),
          let register = symbol("MTRegisterContactFrameCallback", as: MTRegisterFn.self),
          let start = symbol("MTDeviceStart", as: MTStartFn.self) else {
        say("Route B  a required MultitouchSupport symbol is missing on this macOS")
        return ["started": false, "error": "dlsym"]
    }
    mtUnregister = symbol("MTUnregisterContactFrameCallback", as: MTRegisterFn.self)
    mtStop = symbol("MTDeviceStop", as: MTStopFn.self)
    guard let list = createList()?.takeRetainedValue() else {
        say("Route B  MTDeviceCreateList returned nothing")
        return ["started": false, "error": "no device list"]
    }
    let count = CFArrayGetCount(list)
    mtDevices = (0..<count).compactMap { CFArrayGetValueAtIndex(list, $0).map { UnsafeMutableRawPointer(mutating: $0) } }
    // The device list must outlive the callbacks; this tool exits at the end, so keep it alive.
    _ = Unmanaged.passRetained(list)
    var startCodes: [Int32] = []
    for device in mtDevices {
        register(device, mtCallback)
        startCodes.append(start(device, 0))
    }
    say("Route B  MultitouchSupport loaded, \(mtDevices.count) device(s), start codes \(startCodes)")
    return ["started": !mtDevices.isEmpty, "devices": mtDevices.count, "startCodes": startCodes.map { Int($0) }]
}

func stopRouteB() {
    for device in mtDevices {
        mtUnregister?(device, mtCallback)
        _ = mtStop?(device)
    }
}

// MARK: - Phases

struct Phase {
    let label: String
    let seconds: Double
    let instruction: String
    let expectTap3: String
}

let guidedPhases: [Phase] = [
    Phase(label: "tap3", seconds: 22, instruction: "Tap lightly with THREE fingers, exactly 10 times. No click. About a second apart.", expectTap3: "10"),
    Phase(label: "swipe3", seconds: 22, instruction: "Three-finger SWIPES: up, down, left, right. About 8 in total. (Spaces will move; that is fine.)", expectTap3: "0"),
    Phase(label: "scroll2", seconds: 16, instruction: "Two-finger scroll up and down, then about 5 two-finger taps.", expectTap3: "0"),
    Phase(label: "click3", seconds: 14, instruction: "Physical CLICK with three fingers, 5 times. Keep the pointer over an empty area.", expectTap3: "0"),
    Phase(label: "normal", seconds: 22, instruction: "Normal use: move the pointer, one-finger taps, pinch, rest your palm, four-finger swipe.", expectTap3: "0"),
]
let gapSeconds = 5.0

func announce(_ text: String, spoken: String) {
    say("")
    say(text)
    NSSound.beep()
    guard options.speak else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    process.arguments = [spoken]
    try? process.run()
}

func setPhase(_ label: String) {
    currentPhase = label
    logJSON(["type": "phase", "label": label, "t": round3(now() - runStart)])
}

// MARK: - Summary

func stats(_ values: [Double], unit: String) -> String {
    guard !values.isEmpty else { return "none" }
    let s = values.sorted()
    return String(format: "min %.3f  median %.3f  max %.3f %@", s[0], s[s.count / 2], s[s.count - 1], unit)
}

func printSummary(phases: [Phase]) {
    say("")
    say("================ SUMMARY ================")
    for route in ["A", "B"] where (route == "A" ? options.routeA : options.routeB) {
        let mine = results.filter { $0.route == route }
        say("")
        say("Route \(route) (\(route == "A" ? "public gesture-event tap" : "private MultitouchSupport")): \(mine.count) touch sequence(s)")
        for phase in phases {
            let inPhase = mine.filter { $0.phase == phase.label }
            let byFingers = Dictionary(grouping: inPhase, by: \.maxFingers)
                .sorted { $0.key < $1.key }.map { "\($0.key)f x\($0.value.count)" }.joined(separator: ", ")
            let tap3 = inPhase.filter { $0.verdict == "tap3" }.count
            say(String(format: "  %-8@ three-finger taps detected: %d (expected %@)   sequences: %@",
                       phase.label as NSString, tap3, phase.expectTap3, byFingers.isEmpty ? "none" : byFingers))
            let three = inPhase.filter { $0.maxFingers == 3 }
            if !three.isEmpty {
                say("           3-finger duration: \(stats(three.map(\.duration), unit: "s"))")
                if three.allSatisfy({ $0.moveMM != nil }) {
                    say("           3-finger movement: \(stats(three.compactMap(\.moveMM), unit: "mm"))")
                } else {
                    say("           3-finger movement: \(stats(three.map(\.moveNorm), unit: "(normalized)"))")
                }
                say("           3-finger landing spread: \(stats(three.map(\.landSpread), unit: "s"))")
            }
        }
    }

    if options.routeA {
        say("")
        say("Route A raw events:")
        for tap in taps {
            let counts = tap.typeCounts.sorted { $0.key < $1.key }.map { "type \($0.key) x\($0.value)" }.joined(separator: ", ")
            say("  \(tap.name) tap (\(tap.port == nil ? "not created" : tap.mask + " mask")): \(counts.isEmpty ? "no events" : counts); with touches: \(tap.eventsWithTouches); disabled \(tap.disabled)x")
        }
        say("  detector fed by: \(chosenTap.map { taps[$0].name } ?? "nothing (no gesture event carried touches)")   NSEvent conversion failures: \(conversionFailures)")
    }
    if options.routeB {
        say("")
        say("Route B raw frames: \(mtFrames) (\(mtFramesWithContacts) with contacts), most contacts in a frame: \(mtMaxFingers)")
        say("  contact states seen: \(mtStatesSeen.sorted { $0.key < $1.key }.map { "\($0.key) x\($0.value)" }.joined(separator: ", "))")
        say("  layout check: \(mtLayoutViolations == 0 ? "all contacts plausible" : "\(mtLayoutViolations) implausible contact(s): the private struct layout may have changed")")
    }

    if options.routeA, options.routeB {
        let a = results.filter { $0.route == "A" && $0.verdict == "tap3" }
        let b = results.filter { $0.route == "B" && $0.verdict == "tap3" }
        let both = a.filter { x in b.contains { abs($0.start - x.start) < 0.15 } }.count
        say("")
        say("Agreement on three-finger taps: both routes \(both), A only \(a.count - both), B only \(b.count - both)")
    }
    say("")
    say("Thresholds used: duration <= \(options.maxDuration) s, movement <= \(options.maxMoveMM) mm, no click during the touch.")
    if let out = options.out { say("Log: \(out)") }
}

// MARK: - Run

_ = NSApplication.shared   // window-server connection for NSEvent(cgEvent:); no window, no Dock icon
setvbuf(stdout, nil, _IOLBF, 0)

if let out = options.out {
    FileManager.default.createFile(atPath: out, contents: nil)
    logHandle = FileHandle(forWritingAtPath: out)
    if logHandle == nil { fputs("cannot write \(out)\n", stderr); exit(2) }
}

let phases = options.guided
    ? guidedPhases
    : [Phase(label: "free", seconds: options.seconds, instruction: "Free run.", expectTap3: "n/a")]
let totalSeconds = phases.reduce(0) { $0 + $1.seconds } + (options.guided ? gapSeconds * Double(phases.count) : 0)

say("Three-finger tap spike: listen-only, records finger counts and timing only, ends after \(Int(totalSeconds)) s (Control-C ends it sooner).")
var meta: [String: Any] = [
    "type": "meta", "os": ProcessInfo.processInfo.operatingSystemVersionString,
    "guided": options.guided, "seconds": totalSeconds, "maxDuration": options.maxDuration,
    "maxMoveMM": options.maxMoveMM, "started": ISO8601DateFormatter().string(from: Date()),
]
if options.routeA { meta["routeA"] = startRouteA() }
if options.routeB { meta["routeB"] = startRouteB() }
logJSON(meta)

var finished = false
func finish(_ reason: String) {
    guard !finished else { return }
    finished = true
    trackerA.flush()
    trackerB.flush()
    for tap in taps { if let port = tap.port { CGEvent.tapEnable(tap: port, enable: false) } }
    stopRouteB()
    announce("Finished (\(reason)).", spoken: "Finished")
    printSummary(phases: phases)
    logJSON(["type": "end", "reason": reason, "t": round3(now() - runStart)])
    try? logHandle?.close()
    exit(0)
}

// Hard stop even if the main thread is stuck.
DispatchQueue.global().asyncAfter(deadline: .now() + totalSeconds + 10) {
    fputs("watchdog: time limit passed, exiting\n", stderr)
    exit(3)
}

signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
interrupt.setEventHandler { finish("interrupted") }
interrupt.resume()

let idleTimer = DispatchSource.makeTimerSource(queue: .main)
idleTimer.schedule(deadline: .now() + 0.1, repeating: 0.1)
idleTimer.setEventHandler {
    let t = now()
    trackerA.closeIfIdle(now: t)
    trackerB.closeIfIdle(now: t)
}
idleTimer.resume()

if options.guided {
    say("")
    say("Five phases follow. A beep marks each change:")
    for (i, p) in phases.enumerated() { say("  \(i + 1). \(p.label) (\(Int(p.seconds)) s): \(p.instruction)") }
    var offset = 0.0
    for (i, p) in phases.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + offset) {
            setPhase("gap")
            say("")
            say("Get ready for phase \(i + 1) of \(phases.count): \(p.label) …")
        }
        offset += gapSeconds
        DispatchQueue.main.asyncAfter(deadline: .now() + offset) {
            setPhase(p.label)
            announce(">>> PHASE \(i + 1)/\(phases.count)  \(p.label)  (\(Int(p.seconds)) s): \(p.instruction)",
                     spoken: "Phase \(i + 1). \(p.instruction)")
        }
        offset += p.seconds
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + offset) { finish("time limit") }
} else {
    setPhase("free")
    say("")
    say("Listening for \(Int(options.seconds)) s. Touch the trackpad; every touch sequence is printed.")
    DispatchQueue.main.asyncAfter(deadline: .now() + options.seconds) { finish("time limit") }
}

CFRunLoopRun()
