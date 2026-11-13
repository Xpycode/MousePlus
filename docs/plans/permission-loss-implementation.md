# Permission-loss remediation — Implementation Plan (revision 2)

**Created:** 2026-11-13. **Revised:** 2026-11-13 after plan review.
**Status:** Implementation complete — Waves 1–5 (R0–R6) complete 2026-11-13; G1 passed; E1 open
(Part A passed 2026-11-13; Part B authorized, pending).
**Progress:** 7/7 implementation and verification tasks complete; external acceptance E1 open.
**Task states:** unchecked = pending unless a gate is named. This plan owns task status/evidence.
Revision 1 (latch until manual restart, tasks P1–P7) is retained unchanged as
[permission-loss-implementation.v1-superseded.md](permission-loss-implementation.v1-superseded.md).

## Goal and evidence

When MousePlus loses its Accessibility-type permission while running, it removes every event tap
it owns, closes the HUD without committing, and relaunches itself into the existing
permission-setup path. Saved settings are preserved.

Revision 1 treated the November 13 input failure as unexplained. The review found it documented:
a live session-level, head-insert, `.defaultTap` owned by a process that loses trust hangs keyboard
and mouse input system-wide, independent of the tap's mask or callback behaviour. Sources and
corrections: [investigation, review addendum](permission-loss-investigation.md#review-addendum-2026-11-13).
The hazard is therefore the *existence* of our taps after loss, not what our callbacks return.

Source journey: running with trust → loss detected (TCC change notification, tap probe, or trust
read) → synchronous teardown of all taps, monitors and HUD → settings flush → new app instance →
old process terminates → new instance starts untrusted and shows the existing permission setup.

Related: [original incident](../sessions/2026-11-13.md),
[onboarding plan](first-run-trigger-onboarding-implementation.md) (its E1 remains FAILED/open),
[decision record](../decisions.md).

## Decisions and their status

| Choice | Status |
|---|---|
| Self-relaunch on loss, replacing latch-until-manual-restart | **Decided by user, 2026-11-13** |
| Authoritative detection: TCC change notification + throwaway tap probe, trust read as backstop | Review recommendation; adopted here pending plan approval |
| Tap disable is not fatal: probe first, resume only if still trusted | Review recommendation; adopted here pending plan approval |
| Separate harness task before any source work | Review recommendation; adopted here pending plan approval |
| Generation counters, pending-action cancellation, dismissal-monitor readiness, Settings banner rewording (revision 1 P2–P4 parts) | Deferred; re-evaluated in R5 |

## Scope and constraints

- Planning only is authorized now. No source edit, build, test, app control or commit was performed
  to prepare this revision. Preserve existing dirty source and documentation changes.
- **User limits, unchanged:** no live permission-toggle tests on any account; VoiceOver excluded;
  fresh-install acceptance deferred. No TCC reset, simulated physical input, competing-app
  installation or forced quit.
- Self-relaunch is application behaviour. It does not extend agent app-control permission:
  validation in this plan is headless tests plus a build-only check, with no launch handoff.
- Relaunch is bounded: at most one safety relaunch per 60 seconds (persisted timestamp). A second
  loss inside that window, a failed settings flush or a failed launch leaves the process alive
  with all taps removed and no in-process re-arm. The existing menu-bar Restart and Quit remain.
- No new UI. The relaunched instance uses the existing startup-denied path
  (`TriggerOnboardingLaunch` → `showPermissionOnboarding`, `MousePlusApp.swift:338`), which also
  shows the system permission prompt as any untrusted launch does today.
- The first-grant onboarding flow and `PermissionsService` are not modified.
- Undocumented dependency, accepted knowingly: the Darwin notification
  `com.apple.tcc.access.changed`. It is a trigger only; the probe and trust read still decide.
- No private TCC API, no privileged helper, no global release-all, no replay of swallowed input.

## Acceptance criteria

- Loss is detected with Settings closed, including removal of the entry (where `AXIsProcessTrusted`
  can stay stale-true). The probe runs off the main thread; a probe that does not return within its
  deadline counts as loss, so a hung probe cannot block the run loop servicing live taps.
- On loss, before any `await`: every live event tap in the process is disabled and invalidated
  (trigger monitors, Settings hotkey, both recorders), NSEvent monitors owned by triggers and
  dismissal are removed, pressed ownership is cleared and the HUD closes through the
  non-committing `closeRing` path. Teardown is idempotent and fires once.
- After teardown: pending settings are flushed, a new instance is launched, the old process
  terminates. Within the rate-limit window, or if flush or launch fails, the process stays alive
  suspended: no tap, no re-arm from configuration saves, permission grants or queued events.
- A tap-disable event never re-enables by itself. The owner clears pressed state, cancels a held
  invocation, and reports upward. Trust read false or probe false → loss path. Probe true →
  resume. More than three disables in ten seconds → loss path (a relaunch gives fresh taps).
- Tap-install failure for the keyboard trigger no longer falls back to NSEvent monitors
  (`KeyboardTriggerMonitor.swift:43-60`); it reports the failure and requests a probe.
- Healthy operation is unchanged: matching down/up pairs are still consumed, commits execute once,
  rebinding still cancels a held source.
- Trust transitions, notification arrivals, probe results and latency, tap-disable type, teardown
  and the relaunch decision are logged (OSLog, one category), so a recurrence leaves a trace.
- Headless validation and independent review pass. Behaviour under real revocation stays
  unverified until E1; no claim of a verified fix is made from fakes.

## Execution schedule and ownership

Paths are under `01_Project/MousePlus/`; tests under `01_Project/MousePlusTests/`.
Coordinator owns tracking, the package manifest after R0, build resources and any project
membership changes. Builds and test runs are serial. Use master `commands/execute.md` with fresh
task packets when execution is requested.

Dependency graph: R0 → {R1, R2} → R3 → {R4, R5} → R6 → E1. G1 gates R2 and R3 only.
R1/R2 and R4/R5 have disjoint ownership and no mutual prerequisites. R2 does not consume R1: tap
owners report faults through callbacks and R3 connects them to the monitor. No cycles.

Interfaces fixed before dispatch:

- `RuntimeTrustMonitor` (R1): `start(onLoss:)`, synchronous `trustReadIsFalse`,
  `requestProbe(reason:) async -> Bool`; loss callback fires at most once.
- `InputTapRegistry` (R2): every system tap registers on start and unregisters on stop;
  `teardownAll()` is synchronous and main-actor.
- Fault reporting (R2): tap owners expose `onDisabled(reason)` and `onInstallFailed`, plus an
  explicit `resume()`; `TriggerService` forwards them and yields the existing `.cancel(source:)`.
- `RuntimeSafetyCoordinator` (R3): owns the monitor and takes injected effects (teardown, flush,
  launch, terminate, clock, defaults), so integration is testable without `AppDelegate`, which
  shares a file with `@main` and cannot be compiled headless.

## Tasks

### Wave 1 — harness (single task: everything later validates through it)

- [x] **R0: Committed headless test harness** — done 2026-11-13 (commit deferred to G1; see log)
  - Depends on / external gates: none. Adds files only.
  - Owns: proposed `01_Project/Package.swift` (module `MousePlus`, explicit source lists over the
    sources in place, no copies or stubs), `scripts/test-input-safety.sh`, a short coverage note.
  - Context: the November 10 run used `swift test --package-path build/mouse-trigger-20261110/Headless`
    with copied sources and a stub (gitignored). The hosted XCTest target already has a launch
    guard (`MousePlusApp.swift:315`) but stays app-hosted under master `34_testing.md`.
  - Success: the script runs the existing monitor tests that are headless-safe and names the ones
    excluded because they reach unseamed NSEvent monitors
    (`MouseButtonTriggerMonitorTests.swift:58,71`). Scratch and cache paths are redirected under
    `build/`. Manifest placement is confirmed not to change the app build.
  - Backpressure: `scripts/test-input-safety.sh --all` (inspect before first run); authoritative
    `xcodebuild -workspace 01_Project/MousePlus.xcworkspace -scheme MousePlus -configuration Debug build`,
    build only, after inspecting startup/build hooks per `34_testing.md`.
  - Stop/replan: if the manifest cannot sit beside the project without affecting the app build,
    stop and report options; do not move production sources in this task.

### Wave 2 — sensor and tap layer (parallel, disjoint)

- [x] **R1: Runtime trust monitor** — done 2026-11-13, commit `b7db89d` (see Wave 2 log)
  - Depends on: R0. External gates: none (new files only).
  - Owns: new `Services/RuntimeTrustMonitor.swift`, new `RuntimeTrustMonitorTests.swift`.
  - Interface: as fixed above. Injectable trust reader, probe, notification source and clock.
    Production probe: create a session-level `.defaultTap` with a narrow mask, never attach it to
    a run loop, invalidate it in the same call; nil means no access. Runs on a utility queue.
  - Proposed cadence, to be fixed in this task: probe on each TCC notification and on request;
    `AXIsProcessTrusted` read every 500 ms; backstop probe every 5 s.
  - Success: loss by notification, by backstop, by stale-true trust with failing probe, by probe
    deadline; coalesced notification bursts; single loss callback; nothing prompts.
  - Backpressure: `scripts/test-input-safety.sh --suite RuntimeTrustMonitorTests`.

- [x] **R2: Tap registry, fault reporting, no silent re-enable or fallback** — done 2026-11-13,
  commit `1c2c24c` (see Wave 2 log)
  - Depends on: R0. External gates: G1.
  - Owns: new `Services/InputTapRegistry.swift`, `Services/MouseButtonTriggerMonitor.swift`,
    `KeystrokeCaptureRecorder.swift`, `KeyboardTriggerMonitor.swift`, `TriggerService.swift`,
    `TriggerRecorderService.swift`; their tests, new where absent.
  - Success: both system tap classes register and unregister; `teardownAll()` leaves no enabled
    port. Disable (timeout and user-input kept distinct) clears pressed state, yields `.cancel`,
    reports upward and does not re-enable; `resume()` re-enables. Recorders cancel the recording
    on disable. Keyboard install failure reports and installs no NSEvent fallback.
    `TriggerService.stop()` clears active sources; `updateConfig` no longer starts a stopped
    service. Recorder static flags are cleared on teardown. Add the NSEvent seam
    `TriggerRecorderService` needs so its tests run headless, and re-admit the two R0 exclusions.
  - Backpressure: harness suites for mouse, keyboard, trigger service, both recorders, registry.

### Wave 3 — integration (single task: one owner for the shared app file)

- [x] **R3: Loss path, bounded relaunch and suspended fallback** — done 2026-11-13, commit
  `4898e28` (see Wave 3 log)
  - Depends on: R1, R2. External gates: G1.
  - Owns: new `Services/RuntimeSafetyCoordinator.swift`, `MousePlusApp.swift`, new
    `RuntimeSafetyCoordinatorTests.swift`.
  - Success: the monitor starts when runtime is applied (trust plus loaded configuration) and
    stays up with Settings closed. Loss runs teardown synchronously, then the existing
    `performApplicationRestart` route (`MousePlusApp.swift:409`), subject to the 60-second limit.
    Suspended state blocks `applyRuntimeConfiguration`, `handleTriggerEvent`, `showRing` and
    `applySettingsHotkey`. Tap faults route to probe-then-resume or loss, with the burst rule.
    Logging as specified. `AppDelegate` only wires closures.
  - Audit and record, no edits expected: `InputRecorderService`, `InputRecorderWindowController`
    and `Services/HID/IOHIDDeviceInspector.swift` use passive monitors or HID, own no event tap,
    and end with the process. If the audit finds an active tap, add it to the registry here.
  - Backpressure: coordinator suite with fakes covering loss at idle, visible HUD, held trigger,
    active recording, during flush; rate-limited second loss; failed flush; failed launch; late
    queued events; configuration save while suspended. Then the build-only command from R0.

### Wave 4 — verification and review (parallel, disjoint)

- [x] **R4: Full headless matrix and authoritative build** — done 2026-11-13, 117/117, build
  succeeded ([Wave 4 report](permission-loss-wave4-report.md#r4--full-headless-matrix-and-authoritative-build))
  - Depends on: R3. External gates: none.
  - Owns: validation report only.
  - Success: all harness suites pass; related onboarding, routing, recorder and keystroke
    regressions run where the harness supports them, with gaps listed instead of substituting
    app-hosted runs. Build-only succeeds. No launch handoff.
  - Backpressure: `scripts/test-input-safety.sh --all`; the build command above.

- [x] **R5: Independent lifecycle review and deferred-scope decision** — done 2026-11-13, no
  blocker, S1–S3 should-fix to R6 ([Wave 4 report](permission-loss-wave4-report.md#r5--independent-lifecycle-review))
  - Depends on: R3. External gates: none.
  - Owns: review report only; findings return to the owning task.
  - Success: independently trace every tap creation and re-enable site to the registry, the
    teardown-before-await ordering, the relaunch loop guard and the suspended guards. Give a
    reasoned keep-or-drop recommendation for each deferred revision 1 item. No agreement-only pass.
  - Backpressure: file-specific findings with dispositions and affected tests.

### Wave 5 — close implementation evidence

- [x] **R6: Resolve findings and prepare bounded handoff** — done 2026-11-13
  ([execution log](#wave-5--r6-2026-11-13-m1-max)); implemented and fake-validated, not verified
  under real revocation
  - Depends on: R4, R5. External gates: none.
  - Owns: serial corrective edits to earlier task files, final evidence and tracking.
  - Success: material findings resolved and affected checks rerun; artifact identity and exact
    tested scope recorded; "implemented and fake-validated" kept separate from "verified under
    real revocation". Neither this plan's E1 nor onboarding E1 is marked passed from fakes.
  - Backpressure: affected harness suites and build if source changed.
  - **User decisions (2026-11-13, M1 Max):**
    - S1, S2: fix as proposed in the [Wave 4 report](permission-loss-wave4-report.md#findings--r6).
    - S3: extract a seam. The four AppDelegate latch-guard decisions move into a small,
      harness-loadable type that AppDelegate consults, and latched-only tests run headless.
      No app-hosted tests.
    - N4 (**revised by the user the same day**): backstop and notification probes pause while
      the console session is inactive (fast user switching), and one probe runs on
      reactivation. The trust-read poll, requested (fault-routed) probes and the deadline rule
      are unchanged. The first choice, "probe **and** trust read must fail", was withdrawn
      before implementation. It would have disabled stale-true removal detection, which the
      acceptance criteria require. The coordinator's recommendation had missed that conflict.
    - N3, N5, N7: include. N1, N6: deferred. N2: leave as is.

## Gates and external acceptance

- [x] **G1: Checkpoint and base decision (user) — gates R2 and R3** — passed 2026-11-13: user chose
  checkpoint + merge. Checkpoint `bc39d95`, merge of `origin/main` `25f3cc1` (code merged clean and
  identical to checkpoint; six doc conflicts took this branch's newer versions), harness 43/43 after
  merge, branch pushed with remote equality verified.
  - R2 and R3 edit files that already carry uncommitted changes (`MouseButtonTriggerMonitor`,
    `KeystrokeCaptureRecorder`, `TriggerRecorderService`, `MousePlusApp`). The branch has one
    unpushed commit and is three commits behind `origin/main`, including `c5b8e61` (isolate
    permission-sensitive test startup). Without a checkpoint this work cannot be rolled back
    separately. Decision needed: commit the current tree as a checkpoint and merge or rebase
    `origin/main` first, or proceed on the dirty tree knowingly. R0 and R1 are not gated.

- [ ] **E1: Real macOS acceptance — open**
  - Depends on: R6; requires separately authorized user-operated acceptance.
  - Part A, proposed, no toggles: launch with permission already ON, one mouse and one keyboard
    invocation and dismissal, one cancelled recording, Settings and Quit. Stop on the first
    abnormal input response. Since R6, normal tap stops rely on `CFMachPortInvalidate` alone
    (no disable call), so the cancelled recording and Quit also check that typing and clicking
    stay normal afterwards.
  - **Part A result, 2026-11-13, M1 Max: PASSED.** Wave 5 artifact (SHA-256 `479263…6dd0f`)
    replaced the Wave 4 instance by normal quit and was verified running as PID 71030. The
    user reported mouse and keyboard invocation and dismissal, one cancelled recording and
    Settings as normal, with typing and clicking normal throughout. Quit was done after a
    reminder: PID 71030 was still alive about 8 minutes in because Quit had not yet been
    chosen. The unified log shows a single `terminate:`, approved and completed cleanly at
    16:46:46. No MousePlus process remained.
    This is hardware evidence for normal stops that rely on invalidation alone (R6 note 5).
    It says nothing about real revocation.
  - Part B, **authorized by the user 2026-11-13 for exactly one revocation** ([handoff](permission-loss-e1-partb-handoff.md)): one revocation with the fix in
    place. If the limit is ever lifted, the safe shape is the test account, an SSH session open
    from the other Mac, and a timed kill of the app armed before the toggle; one report states
    that ending the owning process restores input immediately.
  - Incident closure and the failed onboarding row need Part B, or an explicit user decision to
    accept the residual risk on fake evidence plus Part A. Neither is assumed here.

## Mapping from revision 1

| Revision 1 | Revision 2 |
|---|---|
| P1 suspension contract + harness | Split: R0 harness, R1 sensor. Generation contract deferred. |
| P2 fail-open interception, capture cancellation | R2, narrowed to tap lifetime, fault reporting, fallback removal. |
| P3 HUD/native callback and pending-action cancellation | Deferred to R5's decision; HUD closes through existing `closeRing` in R3. |
| P4 lifecycle wiring and Settings banner | R3 without UI; banner unchanged. |
| P5, P6, P7 | R4, R5, R6. |
| E1 | E1, split into Part A and unauthorized Part B, with closure condition stated. |

## Known limits

- No source shows that in-process teardown or self-relaunch always wins the race against the
  hang; alt-tab-macos and LinearMouse ship relaunch-on-loss, which is the strongest available
  precedent. The Exposé recovery in the incident is unexplained by any source.
- In the suspended fallback there is no new visible cue beyond what exists today.
- The relaunch shows the system permission prompt, as any untrusted launch does.

## Execution log

### Wave 5 — R6 (2026-11-13, M1 Max)

- **Assignment:** four fresh-context developer agents, one per disjoint file group, in the shared
  checkout. Each used its own `build/r6-*` scratch directory; git worktrees were not used because
  Syncthing would carry them to the other Mac. Agent groups:
  - S1 and N7: tap layer;
  - S2: coordinator;
  - S3: seam, AppDelegate and manifest;
  - N4, N3 and N5: trust monitor, dispatched after the N4 correction.

  The coordinator integrated, ran the full suite and build, and obtained one independent
  read-only review.
- **N4 correction:** the first choice ("probe and trust read must fail") conflicted with
  stale-true removal detection. It was withdrawn and the user re-decided before dispatch; see
  [decisions](../decisions.md).
- **Changes:**
  - **S1:** tap teardown issues no `tapEnable(false)` at all. Invalidation alone destroys the
    tap, so a wedged WindowServer call cannot leave a later tap live. Owners' normal `stop()`
    follows the same rule.
  - **S2:**
    - Flush has a 5 s deadline and launch a 15 s deadline; expiry suspends.
    - The relaunch timestamp is restored only on a definite failure; a timeout keeps it
      consumed. This changes the proposed S2 detail, per review note 3.
    - A late launch success terminates, so two instances never keep running. A late flush is
      ignored.
  - **S3:** `RuntimeArmingGate` holds the four AppDelegate latch guards, tested against a real
    latched coordinator. A source tripwire requires every AppDelegate arming entry point to sit
    inside a gate call; an injected ungated call fails it.
  - **N4:** backstop and notification probes pause while the console session is inactive. The
    backstop re-reads live state (`CGSessionCopyCurrentDictionary`) so a lost notification
    heals within one interval.
  - **N3:** an immediate trust read on each TCC notification.
  - **N5:** no probe tap once the registry is sealed.
  - **N7:** tap callbacks bind their handler before calling it.
- **Validation:**
  - `scripts/test-input-safety.sh --all` → exit 0, `Executed 143 tests, with 0 failures` (15
    suites). Logs: `build/wave5/harness-all-2.log`; coordinator suite alone 30/30.
  - `xcodebuild … -configuration Debug -derivedDataPath build/wave5-build-check build` →
    `BUILD SUCCEEDED`, no warnings in touched files.
  - Artifact `build/wave5-build-check/Build/Products/Debug/MousePlus.app` 0.1.0 (1). Executable
    SHA-256 `479263211b99dfc5869e92de2fa1de76461a405c975b40f08d734f4afd26dd0f`, Developer ID
    FDMSRXXN73, built 15:52. Not launched.
- **Review (independent, read-only):**
  - No blocker. The `withDeadline` single resume, synchronous teardown, stale-true detection
    while the session is active and AppDelegate non-latched equivalence were all checked clean.
  - Fixed: two should-fix test gaps (a vacuous monitoring test; gate wiring untested) and
    notes 3 (timestamp on timeout) and 6 (registry test assertion).
  - Recorded, not fixed:
    - note 4: the sealed check before a probe is check-then-act across a thread hop. Low
      impact: the probe tap is never attached and is invalidated at once.
    - note 5: invalidation-only teardown is unverified on hardware. Folded into E1 Part A.
    - note 7: the trust tick can stop the notification source re-entrantly; safe.
- **Commits:** `9db6bee` (R6), `d4fcb25` (review fixes) and this record. Not pushed.
- **Scope of evidence:** fakes and build only. Neither this plan's E1 nor onboarding E1 is
  passed. Deferred: N1, N6; N2 left as is.
- **Next:** E1 Part A (user-operated, no toggles) once the user authorizes it. Part B stays
  unauthorized under the no-toggle limit.

### Wave 4 — R4, R5 (2026-11-13, M1 Max)

- **Assignment:** R5 to one fresh-context read-only reviewer agent; R4 run by the coordinator in
  parallel (a few commands, and builds/tests keep one writer for `build/`). Coordinator
  spot-checked S1 and S2 against source. Evidence: [Wave 4 report](permission-loss-wave4-report.md).
- **R4:** `scripts/test-input-safety.sh --all` → exit 0, `Executed 117 tests, with 0 failures`
  (14 suites). `xcodebuild … -configuration Debug -derivedDataPath build/wave4-build-check build`
  → `BUILD SUCCEEDED`, no warnings in touched files, no script build phases. Artifact
  `build/wave4-build-check/Build/Products/Debug/MousePlus.app` 0.1.0 (1), not launched or handed
  off. Related out-of-harness suites listed as gaps (onboarding, routing, lifecycle, dismissal,
  editor, ShortcutKit adapter); no app-hosted substitution. The running process is the older
  November 10 Release build, which predates the fix; it was not touched.
- **R5:** no blocker. Tap inventory complete (two `tapCreate` sites), teardown precedes every
  `await`, single-fire holds, no re-arm path while latched. Should-fix for R6: **S1** two-pass
  teardown (invalidate ports before any `tapEnable` IPC); **S2** deadline on flush and launch;
  **S3** tests for the four AppDelegate latch guards. Notes N1–N7 (N4, a probe-only false positive
  looping relaunches, is the most consequential; OS behaviour unverified). All four deferred
  revision-1 items: keep deferred. Suspended-state status-item cue → backlog (new UI, needs approval).
- **Commit:** Wave 4 report and plan/state, documents only. Not pushed.
- **Next:** Wave 5, R6: resolve S1–S3, decide N1, N3–N7 dispositions, rerun affected suites and build.

### Wave 3 — R3 (2026-11-13, M1 Max)

- **Assignment:** one fresh-context developer agent in the main checkout (single-task wave, no
  concurrent writer). Coordinator reviewed the full diff and reran every check itself.
- **Scope correction (coordinator, before dispatch):** ownership extended to
  `Services/InputTapRegistry.swift`, `Services/KeystrokeCaptureRecorder.swift`,
  `Services/TriggerRecorderService.swift`, `Package.swift` and the harness script. Reason: both
  recorders are SwiftUI `@State` objects that `AppDelegate` cannot reach, and nothing stopped a new
  tap being created after loss (pressing Record in Settings while suspended would install a tap in
  an untrusted process). Within approved scope; no product decision.
- **Implemented:** `Services/RuntimeSafetyCoordinator.swift` (`@MainActor`; `RuntimeTrustSensing`
  protocol, `RuntimeTrustMonitor` conforms; states running/relaunching/suspended, `isLatched`).
  Loss entry `handleLoss(cause:)` fires once: latches, then synchronously teardownAll (seals),
  trigger service + Settings hotkey stop, `teardownAllLive()` on both recorder classes (also clears
  the static pass-through flags), non-committing `closeRing`, monitor stop; then a task flushes,
  checks the 60 s limit, writes the timestamp, launches, terminates. Registry seal: `isSealed`,
  `seal()`, `teardownAll()` seals; `SystemEventTapHandle.create` returns nil before `tapCreate` when
  sealed; `register` invalidates instead of storing. Faults: burst (>3 in 10 s) and trust-read
  false → loss synchronously; else probe → resume or loss; install failure → probe only.
  `KeystrokeCaptureRecorder.faultReporter` static closure carries recorder faults. AppDelegate
  wires effects and adds latched guards to `applyRuntimeConfiguration` (after storing the config),
  `handleTriggerEvent`, `showRing`, `applySettingsHotkey`; monitor starts at the end of the first
  unlatched runtime apply. 24 coordinator tests, fakes only.
- **Decisions recorded:** rate-limited loss still flushes, then suspends. Timestamp
  `RuntimeSafety.lastSafetyRelaunchAt` (wall-clock epoch seconds); a failed launch restores the
  previous value; a stored value up to 60 s in the future counts as recent, further ahead is
  ignored (worst case about two windows of suppression). Recorder resume is a no-op (a recorder
  stops its own tap on disable).
- **Deviation:** relaunch calls `flushPendingSettingsChanges`, `launchNewApplicationInstance` and
  `NSApp.terminate` directly instead of `performApplicationRestart`, because the rate-limit check
  must sit between flush and launch. Menu-bar Restart and Quit unchanged.
- **Audit (no edits):** `tapCreate` exists only in `InputTapRegistry.swift` and the trust probe.
  `InputRecorderService` and `DismissMonitor` use passive/local NSEvent monitors;
  `IOHIDDeviceInspector` opens `IOHIDManager` with `kIOHIDOptionsTypeNone` (no seizing);
  `InputRecorderWindowController` checked by grep only (no `tapCreate`).
- **Validation (coordinator):** `scripts/test-input-safety.sh --all` → exit 0, `Executed 117 tests,
  with 0 failures` (93 + 24). `xcodebuild -workspace 01_Project/MousePlus.xcworkspace -scheme
  MousePlus -configuration Debug -derivedDataPath build/wave3-build-check build-for-testing` → exit
  0, `TEST BUILD SUCCEEDED`, no warnings in touched files; first compile of the AppDelegate wiring.
  App-hosted tests compiled, not run. No launch, no handoff. Logs under `build/wave3/`.
- **Carried to R5 review:** AppDelegate guards are compiled but not exercised by tests (the late
  `.cancel` test models the guard); teardown can run inside a tap's own callback; repeated
  teardown via `applicationWillTerminate` after relaunch is untested; a hung flush leaves the
  process latched in `relaunching` with no timeout; a cancelled terminate stays latched; the seal
  is permanent per process; a recorder disable while not recording is not reported; a
  rate-limited loss leaves only the menu-bar Restart as recovery.
- **Commit:** `4898e28` (R3 code and tests); plan/state committed separately. Not pushed.
- **Next:** Wave 4, R4 and R5 (parallel, report-only).

### G1 — checkpoint and base (2026-11-13, M1 Max)

- **User decision:** checkpoint + merge. Checkpoint `bc39d95` (55 paths, explicit staging);
  merge of `origin/main` `25f3cc1`: code auto-merged and identical to the checkpoint tree; six doc
  conflicts resolved to this branch's newer versions. Harness 43/43 after merge; pushed, remote equal.

### Wave 2 — R1, R2 (2026-11-13, M1 Max)

- **Assignment:** two fresh-context developer agents in parallel, each in its own temporary git
  worktree under the session scratchpad (outside Syncthing), because the harness compiles one
  module and concurrent edits in one checkout would break each other's runs. Coordinator reviewed
  both diffs, committed each on its temp branch, cherry-picked onto `fix/hud-live-remediation`,
  resolved the expected list conflicts (`Package.swift`, harness script, harness note), then
  removed both worktrees and branches after verifying full content carry-over.
- **R1 (`b7db89d`):** `Services/RuntimeTrustMonitor.swift` + 12 tests. `@MainActor`; `start(onLoss:)`
  (no reason argument; `lossReason` exposed afterwards), `stop()`, `trustReadIsFalse`,
  `requestProbe(reason:) async -> Bool` (concurrent requests share one probe). Constants: trust read
  0.5 s, backstop probe 5 s, probe deadline 1 s, notification coalescing 0.1 s trailing. Monitor
  stops itself before the loss callback; never re-arms. OSLog `com.xpycode.MousePlus`/`RuntimeSafety`.
  Coordinator corrections: probe comment no longer claims the throwaway tap is never enabled;
  `DarwinTCCNotificationSource.name` made `nonisolated` (deinit isolation warning).
- **R2 (`1c2c24c`):** `Services/InputTapRegistry.swift` (`InputTapDisableReason`, `InputTapHandle`,
  `SystemEventTapHandle`, `InputTapFactory`, `InputTapRegistry.shared`, synchronous idempotent
  `teardownAll()`). Mouse/keyboard monitors and keystroke recorder: disable clears pressed state,
  cancels, reports `onDisabled(reason)`, never re-enables; explicit `resume()`; keyboard NSEvent
  fallback deleted, install failure reports `onInstallFailed`. `TriggerService` forwards faults,
  yields `.cancel` for held sources on disable and on `stop()` (stop-yield is an addition beyond the
  spec), `updateConfig` keeps a stopped service stopped. `TriggerRecorderService` NSEvent seam +
  `teardown()` clearing static flags; `KeystrokeCaptureRecorder.teardown()`. Tests split:
  `KeystrokeCaptureEditorTests` (AppDelegate/editor, app-hosted only). Both R0 exclusions
  re-admitted; `SKIPPED_TESTS` removed. One assertion in `HUDTriggerRoutingTests.swift` (outside
  ownership) updated so it compiles against the new `.tapDisabled(reason)`; no behaviour change.
- **Validation (coordinator, integrated tree):** `scripts/test-input-safety.sh --all` →
  `Executed 93 tests, with 0 failures`. `xcodebuild -workspace 01_Project/MousePlus.xcworkspace
  -scheme MousePlus -configuration Debug -derivedDataPath build/wave2-build-check build-for-testing`
  → `TEST BUILD SUCCEEDED`, no warnings in touched files; app-hosted tests compiled, not run. No
  launch, no handoff. Xcode uses synchronized folders, so no project membership edits were needed.
- **Carried to R3:** wire `triggerService.onDisabled`/`onInstallFailed` to the monitor
  (probe-then-resume or loss, burst rule); loss path must call `InputTapRegistry.shared.teardownAll()`
  **and** `triggerService.stop()` plus both recorder `teardown()`s — after `teardownAll()` alone the
  service still believes it is running and a configuration change would install new taps. The
  `.cancel` yielded by `stop()` arrives asynchronously, so suspended `handleTriggerEvent` must
  ignore it safely. The monitor does no trust check inside `start`; the first read is at 0.5 s.
- **Carried to R5 review:** (1) the probe tap is enabled from `tapCreate` until invalidation
  (microseconds; `otherMouseUp` only) — assess whether that window matters; (2)
  `DarwinTCCNotificationSource` hands a raw pointer to a main-queue block, so a notification queued
  just before the source is released could touch freed memory (the monitor owns the source for its
  lifetime); (3) `SystemEventTapHandle` create/invalidate is verified by reading only; (4)
  `SystemKeystrokeCaptureTap.stop()` can run from inside its own callback on disable; (5) whether
  `TriggerService.stop()` should yield `.cancel`.
- **Commit:** R1 and R2 as separate commits (above); plan/state update committed separately.
  Not pushed (push not authorized for this wave).
- **Next:** Wave 3, R3 (single task; owns `MousePlusApp.swift`).

### Wave 1 — R0 (2026-11-13, M1 Max)

- **Assignment:** one fresh-context developer agent (single-task wave); coordinator reviewed the
  diff and reran every check itself.
- **Created (untracked):** `01_Project/Package.swift` (module `MousePlus`, tools 6.0, Swift 5 mode,
  macOS 14, explicit in-place sources, no copies/stubs, no package dependencies),
  `scripts/test-input-safety.sh` (`--all`, `--suite`, `--list`; scratch, cache, config, security
  and clang module cache under `build/test-input-safety/`), coverage note
  [`docs/testing/input-safety-harness.md`](../testing/input-safety-harness.md). No existing file edited.
- **Module closure:** 12 Models files, `HUDColorResolver`, `HUDMotionPolicy`, `RadialGeometry`,
  `MouseButtonTriggerMonitor`, `TriggerRecorderService`. Suites: ActionTypeCoding (4),
  HUDColorResolver (7), HUDCustomizationCoding (8), HUDMotionPolicy (4), KeystrokePayloadCoding (7),
  MouseButtonTriggerMonitor (3 of 5), RadialGeometry (10).
- **Validation (coordinator):** `scripts/test-input-safety.sh --all` → `Executed 43 tests, with 0
  failures`; both skipped tests absent from the log; no `01_Project/.build` or `.swiftpm`.
  `xcodebuild -workspace 01_Project/MousePlus.xcworkspace -scheme MousePlus -configuration Debug
  -derivedDataPath build/r0-build-check build` (Xcode 27.2, 27B5019j) → `BUILD SUCCEEDED`, no
  `Package.swift` mention in the log; `git status` unchanged by the build. Build only: no launch,
  no handoff. A first attempt exited 137 with no output before compiling and did not recur on retry.
  Isolated derived-data path chosen so a DerivedData copy the user may run is not replaced.
- **Safety inspection:** included tests have no setUp/tearDown; no live tap, CGEvent posting,
  Accessibility prompt, UserDefaults, Application Support, pasteboard or process use. The two
  `TriggerRecorderService.record` tests (live NSEvent monitors) are compiled but `--skip`ped.
- **Exclusions handed to later tasks:** `KeystrokeCaptureRecorderTests` (references `AppDelegate`
  and SwiftUI/MacUIKitSettings editor types; R2 owns this file and must split or seam it);
  `HUDTriggerRoutingTests`, `KeyboardTriggerMonitor` and `TriggerService` closure not yet in the
  harness (R2 adds them). Note for R2: `testReenablesTapAndStopsCleanly` encodes today's silent
  re-enable and must change with the "no silent re-enable" criterion.
- **Commit exception:** not committed. The manifest lists files that are untracked or modified in
  the uncommitted tree (for example `MouseButtonTriggerMonitorTests.swift`), so an R0-only commit on
  `HEAD` would not build. It belongs with the G1 checkpoint.
- **Next:** Wave 2. R1 ready (new files only). R2 blocked on G1 (user: checkpoint commit and
  merge/rebase of `origin/main`, or proceed dirty knowingly).

### Planning

Planning, revision 1: code-audit, panel-review and web-research agents; independent document review.
Planning, revision 2 (2026-11-13): plan review with three agents (source-claim and coverage audit,
platform research, harness feasibility) plus direct reads of the trigger, tap, dismissal, panel and
launch source. Four primary sources re-read directly. Dependency and ownership check: no cycles,
no shared ownership inside a wave, G1 and E1 gates named. Document work only.
