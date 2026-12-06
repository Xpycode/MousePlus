// Permission probe: which macOS permission does a listen-only gesture event tap need?
// Listen-only, never posts or consumes events, never calls a permission request/prompt API,
// never logs touch positions, ends by itself.

import AppKit
import CoreGraphics
import Foundation

let schemaName = "permission-probe/1"
let allowedVerdicts = ["tap-not-created", "created-no-gesture-events", "gesture-events-received"]

// Required result keys and their JSON types.
enum Kind { case string, bool, int, double }
let requiredKeys: [(String, Kind)] = [
    ("schema", .string), ("startedAt", .string), ("durationSeconds", .double),
    ("bundleIdentifier", .string), ("accessibilityTrusted", .bool), ("listenEventAccess", .bool),
    ("tapCreated", .bool), ("gestureEvents", .int), ("gestureEventsWithTouches", .int),
    ("mouseDowns", .int), ("tapDisabledCount", .int), ("osVersion", .string), ("verdict", .string),
]

func isBool(_ v: Any) -> Bool {
    guard let n = v as? NSNumber else { return false }
    return CFGetTypeID(n) == CFBooleanGetTypeID()
}

func validate(path: String) -> [String] {
    guard let data = FileManager.default.contents(atPath: path) else { return ["cannot read \(path)"] }
    guard let obj = try? JSONSerialization.jsonObject(with: data), let d = obj as? [String: Any] else {
        return ["not a JSON object"]
    }
    var problems: [String] = []
    for (key, kind) in requiredKeys {
        guard let v = d[key] else { problems.append("missing key \(key)"); continue }
        switch kind {
        case .string: if !(v is String) { problems.append("\(key) must be a string") }
        case .bool: if !isBool(v) { problems.append("\(key) must be a boolean") }
        case .int:
            if isBool(v) || !(v is NSNumber) || (v as! NSNumber).doubleValue != Double((v as! NSNumber).intValue) {
                problems.append("\(key) must be an integer")
            }
        case .double: if isBool(v) || !(v is NSNumber) { problems.append("\(key) must be a number") }
        }
    }
    if (d["schema"] as? String) != schemaName { problems.append("schema must be \(schemaName)") }
    if let verdict = d["verdict"] as? String, !allowedVerdicts.contains(verdict) {
        problems.append("verdict \(verdict) not allowed")
    }
    return problems
}

func writeResult(_ result: [String: Any], to path: String) -> Bool {
    let url = URL(fileURLWithPath: path)
    do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
        return true
    } catch {
        fputs("write failed: \(error)\n", stderr)
        return false
    }
}

func isoNow() -> String { ISO8601DateFormatter().string(from: Date()) }

func makeResult(startedAt: String, duration: Double, trusted: Bool, listen: Bool, tapCreated: Bool,
                gestures: Int, withTouches: Int, mouseDowns: Int, disabled: Int) -> [String: Any] {
    let verdict = !tapCreated ? "tap-not-created" : (gestures == 0 ? "created-no-gesture-events" : "gesture-events-received")
    return [
        "schema": schemaName, "startedAt": startedAt, "durationSeconds": duration,
        "bundleIdentifier": Bundle.main.bundleIdentifier ?? "none",
        "accessibilityTrusted": trusted, "listenEventAccess": listen, "tapCreated": tapCreated,
        "gestureEvents": gestures, "gestureEventsWithTouches": withTouches, "mouseDowns": mouseDowns,
        "tapDisabledCount": disabled, "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
        "verdict": verdict,
    ]
}

// MARK: - Non-listening modes (return before any event tap code is reached)

let args = Array(CommandLine.arguments.dropFirst())

if args.first == "--validate" {
    guard args.count == 2 else { fputs("usage: --validate FILE\n", stderr); exit(1) }
    let problems = validate(path: args[1])
    problems.forEach { print("INVALID: \($0)") }
    print(problems.isEmpty ? "valid" : "invalid")
    exit(problems.isEmpty ? 0 : 1)
}

if args.first == "--self-test" {
    guard args.count == 2 else { fputs("usage: --self-test OUTFILE\n", stderr); exit(1) }
    var ok = true
    for (tapCreated, g) in [(false, 0), (true, 0), (true, 3)] {
        let r = makeResult(startedAt: isoNow(), duration: 45, trusted: true, listen: false,
                           tapCreated: tapCreated, gestures: g, withTouches: g, mouseDowns: 1, disabled: 0)
        let p = tapCreated ? (g == 0 ? args[1] + ".b" : args[1]) : args[1] + ".a"
        ok = writeResult(r, to: p) && validate(path: p).isEmpty && ok
    }
    // A broken file must be rejected.
    let bad = args[1] + ".bad"
    ok = writeResult(["schema": schemaName, "verdict": "nonsense"], to: bad) && !validate(path: bad).isEmpty && ok
    print(ok ? "self-test passed" : "self-test FAILED")
    exit(ok ? 0 : 1)
}

// MARK: - Listening mode

var duration = 45.0
if let a = args.first, let v = Double(a) { duration = v }
else if let e = ProcessInfo.processInfo.environment["PROBE_SECONDS"], let v = Double(e) { duration = v }
duration = min(600, max(1, duration))

let startedAt = isoNow()
// Checks only; the request/prompt variants are never called.
let trusted = AXIsProcessTrusted()
let listenAccess = CGPreflightListenEventAccess()

var gestureCount = 0, touchCount = 0, mouseDownCount = 0, disabledCount = 0
var tapPort: CFMachPort?

let gestureType: UInt32 = 29
let mask: CGEventMask = (1 << UInt64(gestureType)) | (1 << UInt64(CGEventType.leftMouseDown.rawValue))
    | (1 << UInt64(CGEventType.rightMouseDown.rawValue)) | (1 << UInt64(CGEventType.otherMouseDown.rawValue))

let callback: CGEventTapCallBack = { _, type, event, _ in
    switch type.rawValue {
    case gestureType:
        gestureCount += 1
        // Only the number of touches is read, never their positions.
        if let ns = NSEvent(cgEvent: event), ns.touches(matching: .any, in: nil).count >= 1 { touchCount += 1 }
    case CGEventType.leftMouseDown.rawValue, CGEventType.rightMouseDown.rawValue, CGEventType.otherMouseDown.rawValue:
        mouseDownCount += 1
    case CGEventType.tapDisabledByTimeout.rawValue, CGEventType.tapDisabledByUserInput.rawValue:
        disabledCount += 1
        if let p = tapPort { CGEvent.tapEnable(tap: p, enable: true) }
    default: break
    }
    return Unmanaged.passUnretained(event)
}

tapPort = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                            eventsOfInterest: mask, callback: callback, userInfo: nil)
if let port = tapPort {
    let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
}

let df = DateFormatter()
df.locale = Locale(identifier: "en_US_POSIX")
df.dateFormat = "yyyyMMdd-HHmmss"
let outPath = NSHomeDirectory() + "/Library/Application Support/MousePlusPermissionProbe/result-\(df.string(from: Date())).json"

Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { _ in
    let r = makeResult(startedAt: startedAt, duration: duration, trusted: trusted, listen: listenAccess,
                       tapCreated: tapPort != nil, gestures: gestureCount, withTouches: touchCount,
                       mouseDowns: mouseDownCount, disabled: disabledCount)
    let wrote = writeResult(r, to: outPath)
    exit(wrote ? 0 : 1)
}
CFRunLoopRun()
