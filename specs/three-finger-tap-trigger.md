# Three-Finger Tap Trigger Specification

**Status:** Approved for planning (the user confirmed all six proposed defaults on 2026-12-06; planning questions remain, see Open Questions)
**Created:** 2026-12-06
**Last Updated:** 2026-12-06 (user answers recorded)

**Evidence:** [spike result, 2026-12-06](../docs/sessions/2026-12-06.md#progress); tool and raw
logs in `scripts/spikes/three-finger-tap/`.

---

## Problem Statement

### What problem does this solve?

MousePlus can only be opened with a keyboard shortcut or an extra mouse button. On a MacBook
without a mouse there is no pointer-device trigger at all: the hand is on the trackpad, and the
only way to open the ring is to go to the keyboard. E1 Part B was deferred on December 6 for
exactly this reason (no mouse at hand).

### Who has this problem?

The user on the M1 Max when working without a mouse, and any trackpad-only user of the public
release. The April 29 trigger decision already listed "excludes trackpad-only users" as the
cost of a mouse-button-only trigger.

### How do they solve it today?

By recording a keyboard shortcut in Settings → Triggers. That works, but takes the hand off the
trackpad for a pointer-anchored menu.

- **Choice and why now:** build on the public gesture-event route. The spike showed it detects
  three-finger taps as well as the private multitouch framework does, so the private framework
  and its App Store cost are not needed.
- **Investment and trade-off:** one small trigger source beside the two existing ones. It comes
  ahead of the remaining HUD actions; it does not displace E1 Part B, which still waits for a mouse.
- **Reconsider when:** the listen-only tap cannot be made to follow the permission-loss rules
  (see Technical Considerations), or false triggers show up in daily use that thresholds cannot
  remove, or a macOS update stops delivering gesture events to event taps.

---

## Proposed Solution

### One-Liner

An optional trackpad trigger: a light three-finger tap opens the ring at the pointer, detected
by listening only, without taking any input away from other apps.

### Key Capabilities

1. **Detect** a three-finger tap system-wide: exactly three fingers, down and up within
   0.30 s, no finger travelling more than 4 mm, and no physical click during the touch.
2. **Open the ring** at the pointer in tap-toggle style: it stays open until a slice is clicked,
   Escape is pressed, the user clicks outside, or a second three-finger tap closes it.
3. **Opt in** from Settings → Triggers with one checkbox, off by default, alongside the
   keyboard and mouse triggers (all three can be active together).
4. **Warn about conflicts** in Settings when a macOS trackpad setting would make the same tap do
   two things (three-finger tap set to Look up) or is untested (three-finger drag).
5. **Stay safe on permission loss:** the listener is owned by the same registry as the other
   input taps and is removed with them; it is never re-enabled silently.

### User Flow

1. Source/input: the user's fingers on the built-in trackpad, pointer over any app.
2. User action: enable "Open with a three-finger tap" in Settings → Triggers once; later, tap
   lightly with three fingers.
3. Destination/output: the ring for the frontmost app (or Global, by the existing contextual
   rules) opens centred on the pointer.
4. Observable outcome: the ring appears when the fingers lift; moving the pointer and clicking a
   slice runs its action; swipes, scrolls, clicks and two- or four-finger touches open nothing.

### Usefulness or Feasibility Check

- **Uncertainty (feasibility):** can a three-finger tap be detected reliably system-wide with
  public API on macOS 27?
- **Smallest check:** the listen-only spike tool, both routes side by side, one guided run.
- **Result (2026-12-06, M1 Max built-in trackpad, macOS 27.2):** yes. 35 of 35 taps detected,
  no false positives among 15 three-finger swipes, 9 three-finger clicks, 17 two-finger and
  2 four-finger touches; the public and private routes agreed on all 84 touch sequences. Taps
  lasted 0.07–0.20 s and moved at most 1.1 mm; swipes moved at least 36 mm; clicks lasted at
  least 0.35 s and were all marked by their mouse-down.
- **Still unresolved (usefulness):** whether the trigger is comfortable in daily use without
  accidental openings, especially while typing with a palm near the trackpad. One person and
  one two-minute run do not show that.
- **Smallest check for that:** a week of normal use on the M1 Max with a counter of triggers
  that were dismissed without choosing a slice (logged, not shown). Stop/replan if accidental
  openings happen more than about once a day.
- **New subsystems:** none planned. The private multitouch framework stays out unless a scoped
  decision reopens it.

---

## Acceptance Criteria

Automated tests can cover the classifier and the wiring with fakes. Real trackpad behaviour
needs the user's hands; the Atlas helper cannot produce trackpad gestures. Criteria marked
**(live)** stay open until a signed build passes them on a real trackpad.

### Core Functionality

- [ ] Given the trackpad trigger is off (the default, and the state of every existing
      configuration), when the user taps with three fingers, then nothing happens and
      MousePlus runs no gesture listener.
- [ ] Given the trigger is on and Accessibility is granted, when the user taps lightly with
      three fingers over another app, then the ring opens centred on the pointer when the
      fingers lift. **(live)**
- [ ] Given the ring was opened by a three-finger tap, when the user clicks a slice, then its
      action runs and the ring closes, exactly as with a tap-toggle keyboard trigger. **(live)**
- [ ] Given the ring was opened by a three-finger tap, when the user taps with three fingers
      again, presses Escape or clicks outside, then the ring closes and no action runs. **(live)**
- [ ] Given the frontmost app has its own HUD, when the user taps with three fingers, then that
      app's ring opens; otherwise the Global ring opens (the existing contextual route).
- [ ] Given a touch sequence of three fingers lasting at most 0.30 s with at most 4 mm of
      travel and no mouse-down, when the last finger lifts, then the classifier reports one
      three-finger tap; staggered landing or lifting within that window still counts.
- [ ] Given the keyboard or mouse trigger is also configured, when either is used, then it
      behaves as before; enabling the trackpad trigger changes neither.
- [ ] Given the user ticks or clears the checkbox, when Settings saves, then the listener
      starts or stops immediately without restarting MousePlus, and the choice survives a relaunch.

### Edge Cases

- [ ] Given the trigger is on, when the user swipes with three fingers (Mission Control, Spaces),
      scrolls or taps with two fingers, swipes with four, or rests three fingers for longer
      than 0.30 s, then the ring does not open. **(live)**
- [ ] Given the trigger is on, when the user presses a physical click with three fingers, then
      the ring does not open and the click reaches the app unchanged. **(live)**
- [ ] Given the trigger is on, when the user types for five minutes with palms resting where
      they usually do, then the ring does not open. **(live)**
- [ ] Given the ring is already open from the keyboard or mouse trigger, when a three-finger tap
      arrives, then it follows the same rule as a second trigger press in tap-toggle mode and
      never opens a second ring or leaves one stuck.
- [ ] Given Settings is recording a trigger, when the user taps with three fingers, then the
      ring does not open.
- [ ] Given macOS has three-finger tap set to Look up, when the user opens Settings → Triggers
      with the trackpad trigger on, then a warning explains that the tap will also trigger
      Look up and names the system setting to change. MousePlus does not change system settings.
- [ ] Given a configuration written by this version, when an older build without the trackpad
      trigger loads it, then that build still loads the configuration and its other triggers work.

### Error States

- [ ] Given Accessibility is lost while the trigger is on, when the runtime safety path runs,
      then the gesture listener is removed with every other tap in the same step, no new
      listener is created afterwards, and nothing re-enables it without a relaunch.
- [ ] Given macOS refuses to create the listener, when the trigger is turned on, then Settings
      says the trigger could not be started and why; there is no silent fallback to another
      listening mechanism.
- [ ] Given macOS disables the listener (timeout or user input), when that is reported, then
      MousePlus handles it by the same owner-decides rule as the other taps and logs it.
- [ ] Given a Mac with no trackpad, when the user opens Settings → Triggers, then the option is
      still offered, with a note that it needs a trackpad.

---

## Technical Considerations

### Dependencies

- No new package. `CGEvent.tapCreate` with a listen-only tap for gesture events
  (`NSEvent.EventType.gesture`, raw type 29) plus mouse-down events, and
  `NSEvent(cgEvent:)` → `touches(matching:in:)` to read the touches. All public symbols, but
  system-wide delivery of gesture events to an event tap is observed behaviour, not documented.
- The spike's `SequenceTracker` (`scripts/spikes/three-finger-tap/main.swift`) is the reference
  for the classifier; its eight synthetic cases become the first unit tests.

### Architecture Notes

- **Classifier:** a pure, headless-testable type fed with (time, contacts) frames, as in the
  spike. No AppKit dependency in the classifier itself.
- **Monitor:** a third monitor beside `KeyboardTriggerMonitor` and `MouseButtonTriggerMonitor`,
  owned by `TriggerService`, emitting the existing `TriggerEvent` values with mode `tapToggle`
  on the `contextual` route. `TriggerPhysicalSource` gains a trackpad case.
- **Tap ownership:** `SystemEventTapHandle.create` builds active taps today. The gesture
  listener needs a listen-only variant created through the same registry gate (refused when
  sealed, registered, torn down by `teardownAll()`), with the same no-silent-re-enable rule.
  The existing rule against passive `NSEvent` monitors stays: the listener is a registered tap.
- **Event mask:** gesture events and mouse-downs only. No keyboard events, no pointer movement.
  The callback must stay cheap: in the spike, gesture events arrived at a few hundred per
  second while fingers were down.
- **Configuration:** one new optional field in `TriggersConfig`, decoded with a default of off,
  so existing files and older builds are unaffected. Shape (a new `TriggerBinding` case or a
  plain flag) is a planning decision.
- **Settings UI (wording and place confirmed by the user 2026-12-06; exact file and line still
  to be shown under the UI changes protocol before implementation):** a new
  section "Trackpad Trigger" in `TriggersSettingsView`, between "Mouse Button Trigger" and
  "Global HUD Shortcut". One AppKit checkbox (the existing `AppKitCheckbox`),
  "Open with a three-finger tap", a one-line caption, and the conflict warning in the same
  style as the existing interception warning. No mode control: a tap has no hold.
- **Onboarding:** `TriggerOnboardingPolicy` knows three ring-binding slots (contextual
  keyboard, mouse button, Global HUD). An enabled trackpad trigger should count as a configured
  ring trigger there, so a trackpad-only user is not sent back to trigger setup.

### Performance

- The ring opens when the fingers lift, 0.07–0.20 s after first contact in the spike. No extra
  delay is added; there is no double-tap wait.
- Idle cost with the trigger off is zero (no listener). With it on, work happens only while
  fingers touch the trackpad.

### Security/Privacy

- Listen-only: MousePlus cannot block, change or delay any event through this listener.
- Touch positions are used in memory to measure travel and are never stored or logged. Logs
  carry counts and timings only.
- Permission: MousePlus already requires Accessibility. Whether the listen-only gesture tap
  also needs Input Monitoring is unknown (the spike ran from a terminal that had both).

---

## Out of Scope

- Hold-release from the trackpad (touch and hold three fingers, release to pick).
- Other gestures or finger counts: four-finger tap, double tap, edge taps, force click.
- The private `MultitouchSupport` framework.
- Consuming or suppressing the tap, or changing macOS trackpad settings for the user.
- A Global-route trackpad trigger (always opening the Global ring).
- User-adjustable thresholds in Settings.
- Mac App Store packaging and sandboxing.
- Magic Mouse touch surface.

---

## Open Questions

Answered by the user on 2026-12-06 (all six proposed defaults confirmed):

- [x] **Mode:** tap-toggle only; no hold variant in this version.
- [x] **Second tap:** a second three-finger tap closes the open ring without running an action.
- [x] **Look up conflict:** warn in Settings and leave the trigger working; never refuse to
      enable it and never change system settings.
- [x] **Settings wording and place:** section "Trackpad Trigger", checkbox "Open with a
      three-finger tap", between the mouse trigger and the Global HUD shortcut.
- [x] **Mac without a trackpad:** show the option with a note that it needs a trackpad.
- [x] **Daily-use check:** one week of normal use on the M1 Max, with at most about one
      accidental opening a day, before calling it done.

To resolve during planning or by test:

- [ ] Which permission does the listen-only gesture tap need inside MousePlus: Accessibility
      alone, or Input Monitoring as well? Must be answered without revoking a permission from a
      running MousePlus (that is the E1 Part B hazard); a separately signed test helper is the
      likely route.
- [ ] Does a listen-only tap carry the same input-hang risk after trust loss as an active tap?
      Until shown otherwise it is treated as if it does.
- [ ] External Magic Trackpad: not tested. Is one available for a live check?
- [ ] Tap to click on, and three-finger drag on: not tested (both are off on the M1 Max).
- [ ] Palm rejection: do resting palms show up as extra contacts on the public route, and does
      that hide or fake a three-finger tap?
- [ ] Interaction with an in-progress keyboard or mouse trigger press, in detail.
- [ ] Does the M4 Pro (macOS 15.8.1) deliver the same gesture events? The spike ran only on
      macOS 27.2.

---

## Implementation Notes

*To be filled in during and after implementation.*

### Decisions Made

- 2026-12-06: public gesture-event route chosen over the private multitouch framework, on the
  spike evidence (user approved writing this spec on that basis).
- 2026-12-06: the user confirmed the six product defaults (see Open Questions); the spec is
  approved for planning.

### Deviations from Spec

- None yet.

### Lessons Learned

- None yet.
