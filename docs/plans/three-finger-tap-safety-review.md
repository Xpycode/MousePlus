# Three-finger tap listener: independent safety review (plan task 5.2)

Date: 2026-12-06
Branch: feature/three-finger-tap-trigger (diff `ffd076a..HEAD -- 01_Project`)
Scope: read-only review of the listen-only trackpad tap, its registry/safety integration, callback cost and privacy. No source edited, nothing built or run.

**Blockers: 0** (1 SHOULD-FIX, 3 NIT)

Paths below are relative to `01_Project/MousePlus/`.

## Per-question answers

1. **Registry gate only: YES.** The only `CGEvent.tapCreate` in the feature is `Services/InputTapRegistry.swift:79`, inside `gatedPortCreation` (:90-100), which refuses when `registry.isSealed` (:95). The listener reaches it via `SystemEventTapHandle.create` (`TrackpadTapTriggerMonitor.swift:50-53`). The other `tapCreate` (`RuntimeTrustMonitor.swift:174`) and all `NSEvent` global/local monitors (`InputRecorderService`, `TriggerRecorderService`, `DismissMonitor`) pre-date the feature and the diff adds none (grep of the diff).
2. **Teardown and seal: YES.** `start` registers the handle (`TrackpadTapTriggerMonitor.swift:70`); `teardownAll()` seals, then invalidates all handles (`InputTapRegistry.swift:146-153`). Creation after seal returns nil (:95) so `start` throws (:67) and nothing registers. `register` also refuses and invalidates a sealed-registry handle (:129-133). The start-after-seal race cannot occur: create, register and enable are synchronous on the main actor with no suspension. `resume()` after teardown calls `setEnabled(true)` on an invalidated handle, which no-ops because `port == nil` (:50). `TriggerService.resume` is also guarded by `isRunning` (TriggerService.swift:~141), and `stopTriggerServices` stops it (MousePlusApp.swift:232-235). `updateConfig` on a stopped service does not restart the monitor (TriggerService.swift:~157).
3. **No silent re-enable: YES.** Nothing in the feature calls `setEnabled(true)` except `start` (:71) and `reenable()` (:74-76). `reenable()` is reached only from `TrackpadTapTriggerMonitor.resume()` (:204), from `TriggerService.resume()`, from the coordinator's `resumeTaps` (MousePlusApp.swift:244-246), which runs only after a successful probe (RuntimeSafetyCoordinator.swift:259-268). On a disable event the monitor only resets the sequence and reports (:233-237). Test: `testDisableReportsReasonResetsClassifierAndNeverReenables`.
4. **Minimal mask: YES.** `eventMask` (:36-41) is raw type 29 plus left/right/other mouse-down, which is what `noteClick` needs. Pinned by `testEventMaskIsGestureAndMouseDownsOnly`. No keyboard, mouse-up, drag or scroll types.
5. **Callback cost: acceptable.**
   - Non-gesture events never touch NSEvent: `handle` switches on raw type, and only 29 calls `touchReader` (:239-247). Mouse-downs call `noteClick`, a bool set. Test: `testTouchReaderRunsOnlyForGestureEvents`.
   - The callback runs on the main run loop (source added to `CFRunLoopGetMain`, InputTapRegistry.swift:41), so `MainActor.assumeIsolated` (:19) is not a hop.
   - There is no per-event logging; logs occur only on disable and install failure (:197, :234).
   - Per gesture frame the cost is one `NSEvent(cgEvent:)`, a touches array and a linear identity lookup over at most about 3-5 entries, which is needed for the feature.
   - The idle timer is created only when `classifier.isTracking` (:263-267) and is cancelled on completion, poll-close, `stop()` and disable (:224-229).
6. **No retained or logged touch positions: YES.** Positions exist only in `ThreeFingerTapClassifier.origins` and travel scalars (:22-24), which `reset()` clears on every close (:66-75). `NSTouchContactReader.identities` holds identity objects and small ints, not coordinates, and is reset on completion and poll-close and by `stop()`. Log statements (monitor :197, :234; tally :30, :63; coordinator) carry only error text, the disable reason, and day/count integers. The tally stores counts only.
7. **Burst limit and loss path.**
   - Trackpad disables go to `reportDisabled(source: "trackpad-listener")` (MousePlusApp.swift:427-429) and share `disableTimes` (RuntimeSafetyCoordinator.swift:249-254). The limit is more than 3 reports in 10 s.
   - With trust intact, each report triggers a probe and then `resumeTaps` (:259-268). A disabled tap emits no further events, so a single timeout produces exactly one report. A tap that keeps timing out reports once per re-enable and needs 4 within 10 s to trip.
   - No path sends trackpad faults to the generic handlers: `TriggerService.swift:75-86` routes them to `onTrackpadDisabled` / `onTrackpadInstallFailed` only, and they never cancel held sources. Tested by `testTrackpadDisableReportsOnlyTrackpadCallback`.
   - Caveat: see finding F1. The count is per report, not per cause, so one main-thread stall that disables all live taps now trips the limit with four taps.
8. **Other safety items.**
   - Isolation: the callback is a file-level closure with `assumeIsolated`, matching `MouseButtonTriggerMonitor` (:14-23). The main-run-loop source makes this valid.
   - userInfo is `passUnretained(listener)`, the same pattern as the mouse monitor. The listener is owned by the monitor, which `TriggerService` owns for the app lifetime. `stop()` invalidates the port before releasing, and `handler` is bound once in the callback.
   - `stop()` during an open sequence: `resetSequence()` cancels the timer (:224-229); `testStopClearsHandlerClassifierAndIdleTimer` covers it.
   - Recording-mode suppression is applied at emit (:280), so recorders are never opened over. The classifier still runs while recording, which is harmless.
   - Listen-only, so a stalled callback cannot swallow or delay system input.

## Findings

| # | Severity | Location | Issue | Fix |
|---|----------|----------|-------|-----|
| F1 | SHOULD-FIX | `Services/RuntimeSafetyCoordinator.swift:249-254`, wiring `MousePlusApp.swift:427` | The burst counter counts reports, not events. A single main-thread stall (for example a long synchronous save or a blocked Settings view) makes macOS disable every live tap at once, and each reports. Before this feature the common maximum was 3 taps (contextual keyboard, global HUD, mouse button; plus the settings hotkey monitor if enabled), so a coincident stall gave 3 reports and did not exceed `burstLimit = 3`. With the trackpad listener enabled the same stall gives 4+ reports (exceeds 3), so the coordinator calls `handleLoss` and the app teardown/relaunches/suspends even though trust is intact. The plan's stop condition (Stop/replan, 2nd bullet) covers "often enough", not simultaneous disables. | Count at most one disable per source name per 10 s window when deciding the burst, or de-duplicate reports arriving in the same run-loop turn (for example coalesce for about 100 ms). If separate accounting is not wanted, record a decision to accept; per the plan's stop rule, bring the option to the user rather than raising `burstLimit`. |
| F2 | NIT | `Services/TrackpadTapTriggerMonitor.swift:257-268` | When a non-tap sequence closes on an all-up frame (`feed` returns false, tracking ends), the idle timer is not cancelled in `finishFrame`; it lives until the next 0.1 s poll, which then cancels it and resets the reader (:270-277). Bounded, not a leak. A new sequence in that window reuses the old timer, which is fine. | In `finishFrame`, when `!completed && !classifier.isTracking`, call `resetTouchReader()` and cancel the timer. |
| F3 | NIT | `Services/TriggerService.swift:75-86`, `:128-132` | After a disable the listener state stays `.running` until `resume()` or loss, so Settings may show "running" for the probe duration while the tap is off. Brief; recovery or loss follows. | Optionally report a transient state on `onDisabled`, or accept. |
| F4 | NIT | `Services/TrackpadTapTriggerMonitor.swift:69-71` | If `registry.register` refuses a sealed registry (:129-133 invalidates it), `start` still returns normally and `TriggerService` reports `.running` with a dead handle. Unreachable today because `create` checks the seal first (:95), and a loss path stops the service anyway. | Have `start` check `registry.isSealed` before registering, or make `register` return a Bool and throw on false. |

## Considered, not flagged
- Listen-only tap timeouts: possible in principle, but one report per timeout, recovered via probe; only F1's coincidence scenario matters.
- `NSEvent(cgEvent:)` per gesture frame: unavoidable for touches; avoided for every other event type.
- Pre-existing `RuntimeTrustMonitor` tap and NSEvent monitors: not part of this feature.
- Unretained userInfo: same lifetime pattern as the existing mouse monitor; owner outlives the tap.

## Coordinator disposition (2026-12-06)

- **F1 confirmed, partly pre-existing; deferred to a user decision before X2.** `reportDisabled`
  counts every report, and loss fires at more than 3 in 10 s (`RuntimeSafetyCoordinator.swift:250-251`).
  Without this feature, up to four taps can already be live (contextual keyboard, global keyboard,
  mouse button, settings hotkey), so one main-thread stall that disables all of them reaches 4 > 3.
  The trackpad listener makes that limit reachable with fewer bindings, including the usual
  keyboard-route setup. Whether macOS disables a listen-only tap by timeout at all is unverified.
  The plan's stop rule forbids just raising `burstLimit`, and the coordinator belongs to the
  permission-loss design, so the options go to the user: (a) count disables that arrive within
  about 100 ms as one burst entry (recommended: one stall counts once, repeated disable/resume
  cycles are still caught); (b) count at most one disable per source per window; (c) keep as is and
  watch X2/X3 logs for `disable-burst`.
  **Decided 2026-12-06 (user): (a).** Implemented as `stallCoalesceWindow` = 0.1 s, measured from the
  last counted entry; 4 new tests; 243/243 headless.
- **F2, F3, F4 (NITs): deferred.** F2 is bounded to one 0.1 s poll; F3 is cosmetic; F4 is
  unreachable while `create` checks the seal first. None affects input safety.
