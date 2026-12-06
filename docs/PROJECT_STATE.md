# Project State

**Last updated:** 2026-12-06

## Identity

- **Project:** MousePlus (formerly PointerActions; started 2026-01-09)
- **Purpose:** A pointer-anchored radial menu for macOS, summoned by mouse button or keyboard shortcut, with configurable actions and submenus.
- **Distribution:** Public GPLv3 project; direct download first, Mac App Store feasibility later.
- **Repository:** https://github.com/Xpycode/MousePlus

## Now

- **Phase:** Build — permission-loss remediation implemented (Waves 1–5); E1 Part A passed, E1 open. <!-- Phase changed: 2026-11-13 -->
- **Focus:** Three-finger trackpad tap trigger. The spike passed on December 6 (public gesture-event route: 35 of 35 taps, no false positives). You confirmed all six proposed defaults in the [spec](../specs/three-finger-tap-trigger.md), and an [implementation plan](plans/three-finger-tap-trigger-implementation.md) is ready (13 tasks, 5 waves). Permission-loss E1 Part B is staged on the merged build but deferred until a mouse is available.
- **Blocker:** Onboarding E1 permission restoration FAILED November 13. The loss path (taps removed, bounded self-relaunch, suspended fallback) is implemented, fake-validated and twice independently reviewed (no blocker), and passed Part A with no toggles, but is unverified under real revocation. Fresh-install deferred; VoiceOver excluded. Settings dragging remains unresolved.
- **Next:** `/execute` the [three-finger tap plan](plans/three-finger-tap-trigger-implementation.md), starting with Wave 1 on a new `feature/three-finger-tap-trigger` branch. You asked for this in the next session; nothing has been executed yet. Later: E1 Part B on the merged build, app-hosted suites, then fast-forward `main`.
- **Execution:** [Three-finger tap trigger](plans/three-finger-tap-trigger-implementation.md) — 0/13 tasks; Wave 1 (1.1–1.5) is ready with no prerequisites; execution requested for the next session, not started; external checks X1–X5 open. Also open: [Permission-loss remediation, revision 2](plans/permission-loss-implementation.md) — 7/7 tasks complete; merged with `main` (145/145 headless tests, app-hosted suites not run); E1 Part B staged on the merged build, not run; onboarding E1 remains FAILED/open. Current handoff: [2026-12-06 Resume](sessions/2026-12-06.md#resume).

## Recent

- **2026-12-06 Three-finger tap planned:** You confirmed the six product choices (tap-toggle only, second tap closes, warn on Look up, Settings wording and place, show on Macs without a trackpad, one-week trial). The plan has 13 tasks in 5 waves and five checks that need you or the other Mac. Nothing is built yet.

- **2026-12-06 Merge with main:** The two Macs had diverged (branch Nov 13–15, `main` Nov 18–27). Merged `main` into the branch: kept the permission-safe mouse tap (no silent re-enable, no passive fallback) over main's re-implementation, adopted main's stateless editor preview and coordinate helper, and kept the sidebar profile tree instead of main's profile popup. Ring edits notify synchronously only in Global; App HUDs keep main's path. App and test bundle build; 145/145 headless tests pass; app-hosted suites not run (they launch the app).

- **2026-11-15 E1 Part B prepared:** You authorized one real permission revocation. The staged build, a kill timer that fires with no input, and a short checklist for your own account are ready; the Wave 5 build is running. Not yet run.

- **2026-11-13 E1 Part A:** Passed with permission ON and no toggles. The Wave 5 build was verified running; mouse and keyboard invocation, a cancelled recording, Settings and Quit were all normal, and typing and clicking stayed normal. Real revocation (Part B) is still untested. New backlog item: in the Settings sidebar, G never reaches General.

- **2026-11-13 Wave 5 (R6):** All review findings resolved: taps are destroyed with no system call that could hang, relaunch steps have time limits, the post-loss guards are tested, and probes pause while another user is switched in. A second independent review found no blocker. 143 headless tests pass; Debug build succeeds, not launched.

## Progress

- **Unified Settings workspace:** 8/8 waves complete; automated, adversarial, accessibility, signed-build, and user-driven checks passed.
- **Send Keystroke:** Complete; automated coverage and signed live verification passed.
- **Ring UI:** Complete and live-verified.
- **Ring-controls reorganization (Menu/Inner/Middle/Outer tabs + per-ring labels):** 4/4 waves complete; automated, adversarial, signed-build, and user-driven checks passed.
- **HUD actions:** Window snapping and keystroke delivery work; App Switcher v1 is complete and signed-live verified, including MRU order and rapid re-point safety; menu-bar mirror, system toggles, and screenshots remain.
- **HUD Motion v1:** 5/5 waves complete; automated checks and independent review passed, with overall signed-live acceptance from the user.
- **HUD Opening Styles:** 7/7 tasks complete and signed-live verified on the supported BetterMouse-to-keyboard route. VoiceOver, direct MousePlus mouse triggering and the broad device/geometry performance matrix are deferred before release and remain untested.
- **App-specific HUDs:** 5/5 implementation waves and signed-live Finder/Global acceptance complete on the supported BetterMouse-to-keyboard route.
- **Trigger backend:** Keyboard and standard mouse paths work (the mouse trigger button is consumed, not passed to other apps); advanced Logitech HID++ support remains undecided. Trackpad trigger not started.
- **App HUD inheritance:** complete (from `main`); 11/11 tasks, Atlas and user live acceptance passed on `main` before the merge. [Use Global ring](plans/use-global-ring.md) complete, 4/4 tasks.
- **Selected plan:** Permission-loss remediation revision 2: 7/7 implementation/verification tasks complete (R0–R6), G1 passed, E1 Part A passed, E1 open. Prior onboarding: 7/7 implementation/remediation tasks complete, E1 FAILED/open. Nine backlog items (one new: sidebar type-select for G).

## Risks and Backlog

- Fresh installs ship without a default trigger; onboarding is implemented, with signed live acceptance required before public-release testing.
- Onboarding VoiceOver live acceptance is deferred by user request and remains untested; it is tracked with the Opening Styles accessibility backlog item.
- Capture the alternate MX4 vendor interface and re-capture the MX3S with the current inspector before choosing accept-limitation, HID++ implementation, or Options+ coexistence.
- The menu-bar status icon and General Settings Quit fallback are signed-live verified on the M1 Max.
- Settings writers may still replace a corrupt configuration with defaults; the full deferred-risk list is in `MENU_EDITOR_REVIEW.md`.
- Consider screenshots next if onboarding is deferred; it is the smallest unfinished HUD action and establishes dismiss-before-action behavior.
- Longer-term work includes the menu-bar mirror, recent-app switcher, system toggles, app-aware command rings, and alternative menu layouts.
- HUD motion must remain presentation-only: rapid pointer interaction, native mouse-up commits, action timing, and accessibility semantics cannot depend on animation completion.

## Infrastructure

- **Build:** `xcodebuild -workspace 01_Project/MousePlus.xcworkspace -scheme MousePlus -configuration Debug build`
- **Signing:** Stable per-machine Debug identities are configured on both development Macs so Accessibility permission survives rebuilds.
- **Runtime:** Non-sandboxed AppKit/SwiftUI menu-bar app using an `NSPanel`, global event monitoring, Accessibility APIs, JSON configuration, and UserDefaults settings.
- **Packages:** Adopts GlobalEventMonitors and ShortcutKit; contributes source patterns for GlobalEventMonitors and PermissionsService. See `PACKAGE-NOTES.md`.

## Detail (read only if needed)

- Product and engineering rationale: `decisions.md`
- Session history and handoffs: `sessions/_index.md`
- Current tracker and backlog: `TASKS.md`
- Three-finger tap trigger specification (approved for planning): `../specs/three-finger-tap-trigger.md`
- Three-finger tap trigger implementation plan: `plans/three-finger-tap-trigger-implementation.md`
- First-run trigger onboarding specification: `../specs/first-run-trigger-onboarding.md`
- First-run trigger onboarding implementation plan: `plans/first-run-trigger-onboarding-implementation.md`
- App-specific HUD signed-live completion: `sessions/2026-09-17.md`
- Unified Settings specification: `../specs/unified-settings-workspace.md`
- Sustained-use HUD redesign specification: `../specs/sustained-use-hud-redesign.md`
- HUD action roadmap: `HUD_ACTIONS_PLAN.md`
- App menu-bar mirror (Feature A) implementation plan: `APP_COMMANDS_PLAN.md`
- Dynamic app switcher (Feature C) implementation plan: `APP_SWITCHER_PLAN.md`
- HUD Motion v1 completion and pre-clear handoff: `sessions/2026-09-05.md`
- Completed opening-styles implementation plan: `plans/hud-opening-styles-implementation.md`
- Opening-styles behavior, preview, and acceptance criteria: `../specs/hud-opening-styles.md`
- App-specific HUD behavior, fallback, switching, and acceptance criteria: `../specs/app-specific-huds.md`
- Completed app-specific HUD implementation plan: `plans/app-specific-huds-implementation.md`
- System toggles (Feature D) implementation plan: `SYSTEM_TOGGLES_PLAN.md`
- Help/Feedback/Tip/Appearance Settings plan: `APP_CHROME_SETTINGS_PLAN.md`
- Send Keystroke implementation record: `SEND_KEYSTROKE_PLAN.md`
- Menu-editor findings and deferred risks: `MENU_EDITOR_REVIEW.md`
- HID captures and evidence: `fixtures/`
