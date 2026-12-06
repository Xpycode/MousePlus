# Implementation Plan: Three-Finger Tap Trigger

> **Persists across sessions.** Execute using the shared `commands/execute.md` procedure.
> Repair scheduling errors while preserving task IDs, completed evidence and approved scope.
> Task state/evidence is authoritative here; TASKS links here and holds backlog/inbox.
> Follow the master's `reference/task-state.md` for legacy reconciliation and archival.

**Progress:** 13/13 tasks (Waves 1–5 complete); external acceptance: X1–X5 open (X2 in progress: tap opens the ring; X1 ready); D1 decided (option a).
**Task states:** unchecked = pending / implemented-unverified / blocked (name gate);
checked = complete with required evidence. Task identity includes this plan path plus ID.
**Created:** 2026-12-06. **Status:** in progress; all implementation and verification waves done 2026-12-06; external checks remain (D1 decided).

## Goal

An optional trackpad trigger: a light three-finger tap opens the ring at the pointer in
tap-toggle style, detected by a listen-only event tap that follows the permission-loss rules.

Journey: fingers on the trackpad over any app → tick "Open with a three-finger tap" once in
Settings, Triggers; later tap lightly with three fingers → the frontmost app's ring (or Global)
opens at the pointer → a click on a slice runs it; swipes, scrolls, clicks and two- or
four-finger touches open nothing.

## Specs

- [`specs/three-finger-tap-trigger.md`](../../specs/three-finger-tap-trigger.md): approved for
  planning 2026-12-06; the user confirmed all six product defaults.
- Reference classifier and evidence: `scripts/spikes/three-finger-tap/main.swift`
  (`SequenceTracker`, eight synthetic cases), runs in `scripts/spikes/three-finger-tap/runs/`.

## Acceptance Criteria

The spec's criteria are authoritative; this table maps them to the work that proves them.
Numbering follows the spec's order within each group.

| Spec criteria | Proven by | Kind |
|---|---|---|
| Core 1 (off by default, no listener), Core 8 (toggle starts/stops at once, survives relaunch) | 1.3, 3.1, 5.1; relaunch part in X2 | automated + live |
| Core 6 (classifier thresholds, staggered fingers) | 1.1 | automated |
| Core 5 (app ring or Global by the contextual route), Core 7 (other triggers unchanged) | 3.1, 5.1 | automated |
| Core 2, 3, 4 (opens on lift, slice click runs, second tap/Escape/click outside closes) | 3.1 (ownership rule), X2 | automated + live |
| Edge 1, 2, 3 (swipes/scrolls/other finger counts, physical click, five minutes of typing) | 1.1 (synthetic), X2 | automated + live |
| Edge 4 (ring already open from another trigger), Edge 5 (Settings is recording) | 2.1, 3.1 | automated |
| Edge 6 (Look up warning) | 1.4, 4.1, 5.3; real setting in X2 | automated + live |
| Edge 7 (older build still loads the file) | 1.3 | automated |
| Error 1 (loss removes the listener with every tap, none created after) | 1.2, 2.1, 5.2 | automated + review |
| Error 2 (creation refused: Settings says so, no fallback) | 2.1, 3.2, 4.1 | automated |
| Error 3 (macOS disables the listener: owner decides, logged) | 2.1, 3.2, 5.2 | automated + review |
| Error 4 (Mac without a trackpad still shows the option with a note) | 4.1, 5.3 | automated + visual |
| Daily-use bar (one week, at most about one accidental opening a day) | 3.2 (tally), X3 | live |

---

## Planning decisions

Settled here so tasks do not reopen them. Each can be overturned by review evidence.

1. **Configuration shape:** one plain flag in `TriggersConfig` (`trackpadThreeFingerTap`,
   decoded with `decodeIfPresent`, default off), not a new `TriggerBinding` case. A new case in
   an existing slot would make older builds fail to decode; a new key is simply ignored by them.
2. **Event shape:** the monitor emits one `.down` on finger lift with mode `tapToggle` on the
   `contextual` route and never emits `.up`. `HUDInvocationOwnership.handle` already turns a
   second tap-toggle `.down` on the visible route into a dismiss, and a `.down` during another
   source's hold-release into a dismiss, so the "second tap closes" answer needs no new rule.
3. **Listener creation:** `SystemEventTapHandle.create` gains an `options` parameter (default
   `.defaultTap`); the listener passes `.listenOnly`. Same sealed-registry refusal, same
   registration, same teardown. No `NSEvent` global monitor anywhere in this feature.
4. **Faults use the existing rules, with their own label:** disable and install-failure reports
   go to `RuntimeSafetyCoordinator` as source `trackpad-listener`. Listener disables count toward
   the shared burst limit like any other tap. See Stop/replan.
5. **"Needs a trackpad" note:** a fixed caption line shown on every Mac. No trackpad detection.
6. **Conflict detection:** read-only lookups of `TrackpadThreeFingerTapGesture`,
   `TrackpadThreeFingerDrag` and `Clicking` in `com.apple.AppleMultitouchTrackpad` and
   `com.apple.driver.AppleBluetoothMultitouch.trackpad`. All three keys exist in both domains on
   the M1 Max (macOS 27.2) and read 0 today. Any non-zero tap-gesture value is treated as Look up
   on; the real "on" value is confirmed in X2.
7. **Daily-use counter:** a small per-day tally in UserDefaults (opened by trackpad; closed
   without an action) plus one default-level log line per event. No UI. Default-level lines
   persist without log configuration; read them with `/usr/bin/log`, not the zsh builtin.
8. **Branch:** new `feature/three-finger-tap-trigger` from the current head of
   `fix/hud-live-remediation`. The feature needs `InputTapRegistry`, which `main` does not have
   yet, and a separate branch lets the permission-loss branch fast-forward `main` on its own.

## Stop/replan conditions

- The listen-only listener cannot be made to follow the registry rules (created outside the
  gate, survives `teardownAll()`, or needs a passive monitor to work).
- macOS disables the listener by timeout in normal use often enough to approach the shared burst
  limit. That would take every trigger down through the loss path. Stop and bring options
  (cheaper callback, off-main-thread conversion, separate accounting) instead of raising limits.
- X1 shows the listener needs Input Monitoring in addition to Accessibility. Not a blocker, but
  the onboarding and failure wording change; stop 4.1's wording and bring it to the user.
- X4 shows the M4 Pro (macOS 15.8.1) does not deliver gesture events to an event tap. The
  feature then needs a minimum-OS rule or a different route; scoped decision required.
- X3 exceeds about one accidental opening a day and thresholds cannot remove them.
- Anything would require the private `MultitouchSupport` framework.

---

## Execution schedule and ownership

- **Execution scope/limits:** the user asked on 2026-12-06 for execution in the next session;
  nothing has started. This plan by itself authorizes no push, launch or app control. Before any build or test run, read the master's
  `34_testing.md` and inspect startup effects. App-hosted suites launch the app and stay
  not-run unless separately authorized. Never revoke a permission from a running MousePlus.
- **Coordinator-owned files/resources:** `01_Project/Package.swift` (explicit source and test
  lists; every new file needs an entry), the suite list in `scripts/test-input-safety.sh`,
  `01_Project/MousePlus/MousePlusApp.swift` (shared `@main` file; only 3.2 edits it),
  `build/test-input-safety/` (one harness run at a time), Xcode DerivedData, Git, and all
  tracking documents. The Xcode project uses synchronized folders, so new files need no project
  edit.
- **Validation inside a wave:** agents write code and tests but do not run the shared harness
  concurrently. After a wave returns, the coordinator registers the new files and runs each
  suite serially; failures go back to the owning task.
- **Interfaces to establish before dispatch:**
  - 1.1 → 2.1: `ThreeFingerTapClassifier`, fed `(time, [contact])` frames with positions in
    millimetres plus a click note; reports at most one tap per touch sequence.
  - 1.2 → 2.1: `SystemEventTapHandle.create(mask:callback:userInfo:options:registry:)`.
  - 1.3 → 2.2, 3.1, 4.1: `TriggersConfig.trackpadThreeFingerTap: Bool`.
  - 1.4 → 4.1: `TrackpadSystemSettings.conflicts()` returning Look up on / three-finger drag on /
    tap to click on, through an injectable reader.
  - 2.1 → 3.1: `TrackpadTapTriggerMonitor` with `start(onTap:)`, `stop()`, `resume()`,
    `onDisabled`, `onInstallFailed`, mirroring `MouseButtonTriggerMonitor`.
  - 3.1 → 3.2: `TriggerPhysicalSource.trackpadThreeFingerTap`; trackpad faults distinguishable
    from the other monitors' faults.
  - 3.2 → 4.1: an observable trackpad-trigger status (off, running, could not start).

## Tasks

### Wave 1 (parallel, no dependencies, disjoint files)

- [x] **1.1**: Pure three-finger tap classifier -> `Services/ThreeFingerTapClassifier.swift`
  - Depends on / external gates: none
  - Owns: `Services/ThreeFingerTapClassifier.swift`, `MousePlusTests/ThreeFingerTapClassifierTests.swift`
  - Interface: as above. No AppKit import. Thresholds as named constants: exactly three
    contacts at peak, at most 0.30 s from first contact to last lift, at most 4 mm travel per
    finger, no click during the sequence.
  - Success: the spike's eight synthetic cases pass as unit tests, plus staggered landing and
    lifting inside the window, a fourth finger at any point, a rest longer than 0.30 s, travel
    just under and just over 4 mm, a click during the touch, and two back-to-back taps reported
    as two.
  - Backpressure: `scripts/test-input-safety.sh --suite ThreeFingerTapClassifierTests`

- [x] **1.2**: Listen-only tap creation through the registry gate -> `Services/InputTapRegistry.swift`
  - Depends on / external gates: none
  - Owns: `Services/InputTapRegistry.swift`, `MousePlusTests/InputTapRegistryTests.swift`
  - Interface: `create` gains `options: CGEventTapOptions = .defaultTap`; existing callers compile
    unchanged.
  - Success: a sealed registry refuses a listen-only creation exactly as it refuses an active
    one; existing registry tests still pass; no other behaviour changes.
  - Backpressure: `scripts/test-input-safety.sh --suite InputTapRegistryTests`

- [x] **1.3**: Configuration flag -> `Models/Configuration.swift`
  - Depends on / external gates: none
  - Owns: the `TriggersConfig` type in `Models/Configuration.swift`,
    `MousePlusTests/TriggersConfigTrackpadCodingTests.swift`
  - Interface: `trackpadThreeFingerTap: Bool`, default false, in `init`, decode and encode.
  - Success: a file without the key decodes to off; on and off round-trip; the four existing
    keys encode byte-for-byte as before; a decoder that knows only the four old keys still
    decodes a file written with the new key.
  - Backpressure: `scripts/test-input-safety.sh --suite TriggersConfigTrackpadCodingTests`

- [x] **1.4**: Read-only macOS trackpad settings lookup -> `Services/TrackpadSystemSettings.swift`
  - Depends on / external gates: none
  - Owns: `Services/TrackpadSystemSettings.swift`, `MousePlusTests/TrackpadSystemSettingsTests.swift`
  - Interface: as above. Reads only; never writes a system preference.
  - Success: with a fake reader, each of the three settings is reported from either domain;
    missing keys read as off; nothing is cached across calls.
  - Backpressure: `scripts/test-input-safety.sh --suite TrackpadSystemSettingsTests`

- [x] **1.5**: Permission probe helper (for X1) -> `scripts/spikes/three-finger-tap/permission-probe/`
  - Depends on / external gates: none
  - Owns: that folder only. Does not touch the app target.
  - Success: a script builds the spike's public route (no private framework compiled in) as a
    small signed app with its own bundle identifier, so macOS attributes permission to it and
    not to a terminal. It reports whether the listener was created and whether gesture events
    arrived, writes a result file, and exits by itself after a fixed time with no input needed.
    A short user checklist names the exact folder and the one permission to grant.
  - Backpressure: the build script succeeds and the result-file format is checked with the
    spike's `--self-test`; the helper is not launched by the agent.

### Wave 2 (parallel, disjoint; consumes Wave 1)

- [x] **2.1**: Trackpad tap monitor and system listener -> `Services/TrackpadTapTriggerMonitor.swift`
  - Depends on: 1.1, 1.2. External gates: none
  - Owns: `Services/TrackpadTapTriggerMonitor.swift`, `MousePlusTests/TrackpadTapTriggerMonitorTests.swift`
  - Interface: as above. A tap protocol with a fake for tests, as `MouseButtonTriggerTapping`.
  - Success: the listener's mask is gesture events (raw type 29) and mouse-downs only; it is
    registered on start and unregistered on stop; a refused creation calls `onInstallFailed`
    and installs nothing else; a disable calls `onDisabled` and is never re-enabled except by
    `resume()`; a tap while `TriggerRecorderService` is recording emits nothing; touch
    positions are never logged; non-gesture events take a path with no `NSEvent` conversion.
  - Backpressure: `scripts/test-input-safety.sh --suite TrackpadTapTriggerMonitorTests`

- [x] **2.2**: Trackpad trigger counts as a configured ring trigger -> `Utilities/TriggerOnboardingPolicy.swift`
  - Depends on: 1.3. External gates: none
  - Owns: `Utilities/TriggerOnboardingPolicy.swift`, `MousePlusTests/TriggerOnboardingPolicyTests.swift`
  - Interface: `hasRingBinding` is true when only the trackpad flag is on;
    `eligibleRingBindings` keeps its existing order with the trackpad entry last, so guidance
    for existing users does not change.
  - Success: a trackpad-only configuration resolves to `configured`, not `triggerSetup`;
    existing policy tests still pass.
  - Backpressure: admit the policy and its tests to the headless package if their source
    closure allows; otherwise the task stays implemented-unverified until app-hosted suites are
    authorized. Record which.
  - Recorded: admitted headless (closure is `Configuration.swift` + `HUDTriggerRouting.swift`); 15/15.

### Wave 3 (serial integration: shared service, then the shared `@main` file)

- [x] **3.1**: Trigger service integration -> `Services/TriggerService.swift`
  - Depends on: 1.3, 2.1. External gates: none
  - Owns: `Services/TriggerService.swift`, `MousePlusTests/TriggerServiceTests.swift`
  - Interface: as above.
  - Success: flag off starts no monitor; flag on starts it; toggling through `updateConfig`
    starts or stops only the trackpad monitor; `stop()` and `resume()` include it; a tap yields
    one `.down` (contextual route, `tapToggle`, current pointer location) and no `.up`; a
    stopped service stays stopped. Ownership tests cover a second tap closing the ring and a tap
    during another source's hold-release.
  - Backpressure: `scripts/test-input-safety.sh --suite TriggerServiceTests`
  - Recorded: 16/16 `TriggerServiceTests` (10 new) and 3/3 `TrackpadHUDOwnershipTests`; schedule
    repair: `HUDInvocationOwnership` moved unchanged out of `MousePlusApp.swift` so the ownership
    tests run headless.

- [x] **3.2**: App wiring, status and daily-use tally -> `MousePlusApp.swift`
  - Depends on: 3.1. External gates: none
  - Owns: `MousePlusApp.swift` (coordinator-serialized), new `Services/TrackpadTriggerStatus.swift`,
    new `Utilities/TrackpadTriggerTally.swift`, `MousePlusTests/TrackpadTriggerTallyTests.swift`
  - Success: trackpad faults reach `RuntimeSafetyCoordinator` as `trackpad-listener`; an install
    failure with trust intact leaves the status at "could not start" with no retry and no
    fallback; every `TriggerPhysicalSource` switch handles the new case; the tally counts rings
    opened by the trackpad and those closed without an action, per day, and logs one
    default-level line each with counts only.
  - Backpressure: `scripts/test-input-safety.sh --all`, then the Debug build (build only)
  - Recorded: 5/5 `TrackpadTriggerTallyTests`; `--all` 223/223; Debug build succeeded, not
    launched. No exhaustive `TriggerPhysicalSource` switch exists; the one `if case .mouseButton`
    (`replaceRingInvocation`) correctly treats the trackpad as non-mouse. App hooks for the tally
    are not headless-testable; they are covered by X2/X3.

### Wave 4 (single task: one view file)

- [x] **4.1**: Settings section -> `Views/TriggersSettingsView.swift`
  - Depends on: 1.3, 1.4, 2.2, 3.2. External gates: wording changes if X1 finds a second
    permission (see Stop/replan).
  - UI changes protocol: similar control is the "Mouse Button Trigger" section
    (`TriggersSettingsView.swift:67`) and the interception warning (`:88`). New section
    "Trackpad Trigger" goes between "Mouse Button Trigger" (`:67`) and "Global HUD Shortcut"
    (`:71`). One `AppKitCheckbox` (`AppKitControls.swift:63`), label "Open with a three-finger
    tap", a caption line that says it needs a trackpad, the Look up warning and the untested
    three-finger-drag note in the interception warning's style, and the "could not start"
    message. No raw SwiftUI controls. Wording and place were confirmed by the user on
    2026-12-06; approving this plan confirms the location.
  - Owns: `Views/TriggersSettingsView.swift`, `MousePlusTests/TrackpadTriggerSettingsTests.swift`
  - Success: ticking and clearing the box saves the flag through the existing trigger save
    path; warnings appear only while the box is ticked and the conflict exists; onboarding
    guidance has wording for a trackpad-only user; existing sections are unchanged.
  - Backpressure: Debug build (build only); the new test suite if its closure is headless-safe.

### Wave 5 (verification)

- [x] **5.1**: Full headless suite and authoritative build
  - Depends on: 4.1. External gates: none
  - Owns: evidence only; the coordinator serializes the harness and the build.
  - Success: every headless suite passes, with the count compared to the last known-good 145;
    `xcodebuild -workspace 01_Project/MousePlus.xcworkspace -scheme MousePlus -configuration Debug build`
    succeeds. The build is not launched by this task.
  - Backpressure: `scripts/test-input-safety.sh --all` and the build command above.
  - Recorded: `--all` → 239/239, rc 0 (145 baseline + 94 added by this plan; equal to Wave 4's
    239). Debug `xcodebuild` rc 0, BUILD SUCCEEDED, no warnings in touched files. Artifact
    `~/Library/Developer/Xcode/DerivedData/MousePlus-hbrauxrsfhyxtxhlhgdfthyalmmi/Build/Products/Debug/MousePlus.app`;
    not launched on the user's desktop.

- [x] **5.2**: Independent review of the listener's safety
  - Depends on: 4.1. External gates: none
  - Owns: a review report under `docs/plans/`; findings return to the owning task.
  - Scope: the listener is created only through the registry gate, torn down by
    `teardownAll()`, refused after sealing and never re-enabled silently; the mask is minimal;
    the callback is cheap at a few hundred events a second; no touch position is stored or
    logged; listener disables cannot push a healthy app into the loss path in normal use.
  - Success: no blocker; should-fix items resolved or explicitly deferred with a reason.
  - Recorded: fresh-context `quality-reviewer`, read-only →
    [three-finger-tap-safety-review.md](three-finger-tap-safety-review.md). Blockers: 0. Questions
    1–6 and 8 pass. F1 (should-fix, burst limit counts every report, partly pre-existing) is
    deferred with a reason to the user decision **D1** below; NITs F2–F4 are deferred.

- [x] **5.3**: Visual check of the Settings section in the Atlas helper
  - Depends on: 5.1. External gates: none
  - Owns: screenshots under `docs/sessions/evidence/`.
  - Success: the section, checkbox, caption and the off state look right beside the existing
    sections, in the hidden helper only. Atlas cannot produce trackpad gestures, so this proves
    layout and wording, not detection.
  - Recorded: the 5.1 build ran in AppAtlas only (executable under `/Users/Shared/Atlas/Open/…`).
    Triggers → "Trackpad Trigger" sits between "Mouse Button Trigger" and "Global HUD Shortcut";
    checkbox off by default, caption "Needs a built-in or Magic Trackpad. Tap lightly with three
    fingers to open, tap again to close." Ticking saved ("Saved") and switched the setup card to
    the trackpad-only wording; clearing restored "Choose how to open MousePlus" and value false.
    No warnings shown (helper's trackpad settings off; the warning paths stay for X2). App closed,
    copy removed, `atlas cleanup` empty. Evidence:
    [off](../sessions/evidence/2026-12-06/trackpad-section-off.png),
    [on](../sessions/evidence/2026-12-06/trackpad-section-on.png).

## External checks

- [ ] **X1**: Which permission the listener needs
  - Depends on: 1.5. Requires: the user, about five minutes, on the M1 Max.
  - Gates: the failure and onboarding wording in 4.1 and any public-release statement about
    permissions. Does not gate Waves 1–3.
  - Success / verification: the helper, granted Accessibility only, either receives gesture
    events or does not; the result file is kept. MousePlus's own permissions are not touched.
  - While unavailable: build on; 4.1 words the failure message without naming a permission.

- [ ] **X2**: Live acceptance on the M1 Max with a signed build
  - Depends on: 5.1, 5.2, 5.3. Requires: the user's hands on the built-in trackpad. The build
    handoff follows the standing fresh-build authorization; it replaces the running staged
    E1 Part B instance, whose files stay at `/Users/Shared/MousePlus-E1B/merged-20261206/`.
  - Gates: every criterion marked (live) in the spec; overall completion.
  - Success / verification: tap opens the ring over another app; a slice click runs it; a
    second tap, Escape and a click outside each close it; swipes, scrolls, a three-finger
    click, two- and four-finger touches and a long rest open nothing; five minutes of typing
    opens nothing; the choice survives a relaunch; with Look up switched on by the user the
    warning appears and the real setting value is recorded; one pass each with tap to click on
    and with three-finger drag on (the user changes and restores those settings).

- [ ] **X3**: One week of daily use
  - Depends on: X2. Requires: a week of normal work on the M1 Max.
  - Gates: calling the feature done.
  - Success / verification: the tally shows at most about one ring a day closed without an
    action. More than that: stop and replan thresholds.

- [ ] **X4**: Gesture events on the M4 Pro (macOS 15.8.1)
  - Depends on: none (the existing spike tool is enough). Requires: the other Mac.
  - Gates: offering the trigger on macOS 14 and 15. Does not gate M1 Max work.
  - Success / verification: one guided spike run there; result recorded like the December 6 run.

- [ ] **X5**: External Magic Trackpad
  - Depends on: X2. Requires: a Magic Trackpad, if one is available.
  - Gates: nothing if unavailable; then it is recorded as an untested limitation.

Not part of this plan but related: permission-loss E1 Part B is still open. Whether a
listen-only tap can hang input after trust loss is unknown and cannot be tested without a real
revocation, so the listener is treated as if it can. Run Part B as staged, with the trackpad
trigger off, before adding it to that test.

---

## Operational Learnings

- Wave 1 (2026-12-06): parallel agents shared one checkout safely by validating with
  per-agent `swift test --scratch-path` directories; the coordinator pre-registered placeholder
  files in `Package.swift` first. One agent saw a transient compile failure while another
  agent's file was mid-edit; a retry cleared it. Reuse this pattern for Wave 2.
- 1.1 deviation (accepted): the classifier falls back to normalized travel (0.04) when any
  compared finger pair lacks millimetres; the spike used millimetres if any pair had them.
  `closeIfIdle(now:)` only closes when polled, so 2.1 must poll it with a real clock.
- 2.1 (accepted interface for 3.1): `TrackpadTapTriggerMonitor(tap:touchReader:clock:scheduleIdlePoll:isRecording:pointerLocation:)`,
  all defaulted; `start(onTap: (CGPoint) -> Void)`, `stop()`, `resume()`, `onDisabled`,
  `onInstallFailed`. The point is `NSEvent.mouseLocation` (Cocoa coordinates), because an
  idle-closed tap has no completing event. The idle poll is a 0.1 s main-run-loop timer that
  runs only while a sequence is open. The real `NSTouch` conversion (`NSTouchContactReader`)
  is copied from the spike and untested until X2.
- 2.1 review fix (coordinator): gesture events with no touches are now skipped, as in the
  spike; feeding them read as "all fingers lifted" and could turn a swipe into a tap
  (`testGestureEventWithoutTouchesDoesNotCloseSequence`, red then green).
- 2.2: the trackpad `RingBinding` carries `binding: .none`; consumers must branch on `slot`.
  `TriggersSettingsView.swift:422` does not yet, so 4.1 must add trackpad-only guidance there.
- Wave 3 schedule repair (coordinator): `HUDInvocationOwnership` lived in the `@main` file, outside
  the headless package, so 3.1's ownership tests could not run. It moved unchanged to
  `Utilities/HUDInvocationOwnership.swift` before dispatch.
- 3.1 (accepted interface for 3.2/4.1): `TriggerService` gains `onTrackpadDisabled`,
  `onTrackpadInstallFailed` (trackpad faults never reach `onDisabled`/`onInstallFailed`),
  `TrackpadListenerState` (`off`, `running`, `couldNotStart`), `trackpadListenerState` and
  `onTrackpadListenerStateChange` (fires on real change only; a start reports only its final
  state; a disable leaves it unchanged; a later install failure sets `couldNotStart`).
- 3.2 (for 4.1): the Settings section reads `TrackpadTriggerStatus.shared.state` (`@Observable`,
  main actor). Tally semantics: a ring counts as opened by the trackpad only once it is actually
  presented; "with an action" means `requestClose` fired (an action ran or the center Settings
  control was pressed). A second tap, Escape, a click outside and a loss-path close all count as
  closed without an action, so X3's number is an upper bound on accidental openings. A replace to
  a non-trackpad source drops the ring from the tally. Data: UserDefaults
  `TrackpadTriggerTally.daily`, 30 days; log category `TrackpadTally` at notice level.
- Wave 4 schedule repair (coordinator): `TriggerOnboardingGuidance` lived in the view file, so
  its suite was app-hosted. It moved unchanged to `Utilities/TriggerOnboardingGuidance.swift`;
  `Utilities/KeyCodeNames.swift` (AppKit/Carbon only, for `TriggerBinding.displayString`) joined
  the headless package, and `TriggerOnboardingGuidanceTests` (6) became headless. 4.1 also owned
  a new pure `Utilities/TrackpadTriggerSettingsPresentation.swift` (strings + warning selection)
  so the section's logic is headless-tested; the view only renders it.
- 4.1 (for 5.2/5.3/X2): warnings show only while the box is ticked; conflicts are re-read on
  appear and on every toggle (no polling); the status is read live from
  `TrackpadTriggerStatus.shared`. Onboarding shows trackpad wording only when the trackpad is the
  sole configured trigger (the policy lists it last). The flag's save path is the coordinator's
  `edit([.triggers])`, not headless-testable; X2 checks it live. The could-not-start text names no
  permission (X1 open).
- 1.5: the spike's `--self-test` only tests its classifier, so the probe checks its own result
  format (`--self-test`, `--validate`). Its listening path is compiled but has never run.

## Blocked Tasks

- None.

## Open decisions

- **D1 — decided 2026-12-06 (user): option (a), one stall counts once.** Disables within 100 ms of
  the last counted burst entry share that entry (`RuntimeSafetyCoordinator.stallCoalesceWindow`);
  each still gets its trust read, probe and resume. Gap measured from the last *counted* entry, so a
  steady stream is still caught. Options were in the
  [safety review](three-finger-tap-safety-review.md#coordinator-disposition-2026-12-06).

---

## Execution Log

| Wave / task IDs | Assignments or serial reason | Validation / evidence | Commits or exception | Remaining gates / next action or stop reason |
|---|---|---|---|---|
| Wave 1: 1.1, 1.2, 1.3, 1.4, 1.5 (2026-12-06) | Five parallel fresh-context agents, disjoint files; coordinator owned `Package.swift`, the harness suite list and Git | Each agent ran its suite in an isolated scratch build (1.1: 15/15; 1.2: 24/24 incl. monitor suites; 1.3: 17/17; 1.4: 8/8). Coordinator: `scripts/test-input-safety.sh --all` → 175/175 (145 before + 30 new), rc 0. 1.5: `build.sh` signed with Apple Development; `--self-test` and `--validate` passed; never launched in listening mode. No Xcode app build in this wave (not required; 3.2 and 5.1 build) | `4ab021e` (1.1–1.4), `6a3cb02` (1.5) | Next: Wave 2 (2.1, 2.2). X1 can run now (user, about five minutes, `permission-probe/CHECKLIST.md`) |
| Wave 2: 2.1, 2.2 (2026-12-06) | Two parallel fresh-context agents, disjoint files; coordinator pre-registered both in `Package.swift` and the harness list, reviewed both diffs and fixed one 2.1 finding (touchless gesture events) with a red-then-green test | Agents in isolated scratch builds (2.1: 14/14 + 19 neighbouring; 2.2: 15/15). Coordinator: `scripts/test-input-safety.sh --all` → 205/205 (175 + 15 monitor + 15 policy, now headless), rc 0. No Xcode app build (3.2 and 5.1 build) | `ac7c8a0` (2.1, 2.2) | Next: Wave 3, 3.1 then 3.2 (serial). X1 still open for the user |
| Wave 3: 3.1, 3.2 (2026-12-06) | Serial (3.2 consumes 3.1's interface and edits the shared `@main` file): one fresh-context agent each. Coordinator first moved `HUDInvocationOwnership` out of `MousePlusApp.swift` (schedule repair), pre-registered 3.2's files in `Package.swift` and the harness list, and reviewed both diffs (no findings) | Coordinator: after 3.1 `--all` → 218/218; after 3.2 `--all` → 223/223, rc 0; `xcodebuild … -configuration Debug build` rc 0, BUILD SUCCEEDED, no warnings in touched files. Build not launched: intermediate (no Settings control yet), and the staged E1 Part B instance is running | `5333890` (3.1 + ownership move), `4d0b9b6` (3.2) | Next: Wave 4, 4.1 Settings section. X1 still open for the user |
| Wave 4: 4.1 (2026-12-06) | Single task: one fresh-context agent (Sonnet). Coordinator first moved `TriggerOnboardingGuidance` out of the view (schedule repair), added `KeyCodeNames` to the package, pre-registered the new presentation file and suite, and reviewed the diff (no findings) | Agent: 3 suites 31/31; Debug `xcodebuild` BUILD SUCCEEDED, no warnings in touched files, not launched (intermediate). Coordinator: `scripts/test-input-safety.sh --all` → 239/239 (223 + 6 moved + 10 new) | `4734265` (4.1 + move) | Next: Wave 5, 5.1 and 5.2 (parallel), then 5.3. X1 still open for the user |
| Wave 5: 5.1, 5.2, 5.3 (2026-12-06) | 5.1 coordinator (shared harness and DerivedData, one writer); 5.2 one fresh-context read-only `quality-reviewer` in parallel with 5.1; 5.3 coordinator in AppAtlas after 5.1 | 5.1: `--all` 239/239 rc 0; Debug build rc 0, not launched. 5.2: Blockers 0; F1 confirmed by coordinator (partly pre-existing), deferred to D1; NITs deferred. 5.3: section, caption, off/on states and onboarding wording verified by screenshot; helper cleaned up | `fe4ee43` (5.1–5.3) | Next: D1 decision, then X2 live acceptance (fresh signed build handoff). X1 still open for the user |
| D1 (2026-12-06) | Coordinator, serial: small safety-critical change in one file plus its tests | `--all` 243/243 rc 0 (239 + 4 new: one stall counts once with every probe kept; four separate stalls still loss; steady 40 ms stream still caught; clock stepped back does not coalesce). Debug build rc 0, Developer ID (FDMSRXXN73), in `build/d1-2026-12-06` | see git log | Next: X2 live trackpad test with this build. X1 still open |

---
*Keep active while required work or acceptance is incomplete. On completion, archive with execution
evidence and update incoming links before retiring the active copy.*
