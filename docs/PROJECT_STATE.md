# Project State

**Last updated:** 2026-12-06

## Identity

- **Project:** MousePlus (formerly PointerActions; started 2026-01-09)
- **Purpose:** A pointer-anchored radial menu for macOS, summoned by mouse button or keyboard shortcut, with configurable actions and submenus.
- **Distribution:** Public GPLv3 project; direct download first, Mac App Store feasibility later.
- **Repository:** https://github.com/Xpycode/MousePlus

## Now

- **Phase:** Build — permission-loss remediation implemented (Waves 1–5); E1 Part A passed, E1 open. <!-- Phase changed: 2026-11-13 -->
- **Focus:** Three-finger trackpad tap trigger. All five waves of the [plan](plans/three-finger-tap-trigger-implementation.md) are done on `feature/three-finger-tap-trigger`: tests, build, an independent safety review (no blockers) and an Atlas check of the Settings section passed. Not yet tried live with a trackpad. Permission-loss E1 Part B is staged on the merged build but deferred until a mouse is available.
- **Blocker:** Onboarding E1 permission restoration FAILED November 13. The loss path (taps removed, bounded self-relaunch, suspended fallback) is implemented, fake-validated and twice independently reviewed (no blocker), and passed Part A with no toggles, but is unverified under real revocation. Fresh-install deferred; VoiceOver excluded. Settings dragging remains unresolved.
- **Next:** X2, your live trackpad test with the fresh D1 build (`build/d1-2026-12-06`). Optional any time: X1 with the probe (`scripts/spikes/three-finger-tap/permission-probe/CHECKLIST.md`). Later: E1 Part B on the merged build, app-hosted suites, then fast-forward `main`.
- **Execution:** [Three-finger tap trigger](plans/three-finger-tap-trigger-implementation.md) — 13/13 tasks; Waves 1–5 complete (239/239 headless tests, Debug build OK, review Blockers 0, Atlas check passed); D1 decided and implemented (243/243); awaiting external checks X1–X5 (X1, X2 ready for you). Also open: [Permission-loss remediation, revision 2](plans/permission-loss-implementation.md) — 7/7 tasks complete; merged with `main` (app-hosted suites not run); E1 Part B staged on the merged build, not run; onboarding E1 remains FAILED/open. Current handoff: [2026-12-06 Resume after Wave 5](sessions/2026-12-06.md#resume-after-wave-5).

## Recent

- **2026-12-06 D1 decided:** one stall now counts once toward the safety limit (disables within 100 ms share one entry; repeated cycles are still caught). 243 headless tests pass; fresh signed build in `build/d1-2026-12-06`.

- **2026-12-06 Three-finger tap Wave 5:** Verification is done: 239 tests pass, the app builds, an independent safety review found no blockers, and the Settings section looks right in the Atlas helper. The review raised one question for you (D1): a single input stall can trip the shared safety limit, and the trackpad listener makes that easier to reach. Not yet tried live.

- **2026-12-06 Three-finger tap Wave 4:** Settings → Triggers now has a "Trackpad Trigger" section with the "Open with a three-finger tap" checkbox, a needs-a-trackpad note, and warnings for Look up, three-finger drag and a listener that could not start. A trackpad-only setup gets its own setup wording. 239 headless tests pass and the app builds; not yet tried live.

- **2026-12-06 Three-finger tap Wave 3:** The trackpad tap now reaches the ring: a tap opens it in tap-toggle style and a second tap closes it, listener faults go through the same safety path as the other triggers, and a daily tally counts rings closed without an action. 223 headless tests pass and the app builds; there is no Settings checkbox yet.

- **2026-12-06 Three-finger tap Wave 2:** The trackpad listener (listen-only, through the safe tap gate, no fallback) and the onboarding change (a trackpad-only setup counts as configured) are built and tested; 205 headless tests pass. Review caught one bug before commit: touchless gesture events could have turned a swipe into a tap. Still not wired into the app.

- **2026-12-06 Three-finger tap Wave 1:** The tap classifier, a listen-only option on the safe tap factory, the off-by-default setting, the macOS trackpad-settings lookup and a permission probe app are built and tested (175 headless tests pass). Nothing is wired into the app yet; the probe has not been run.

## Progress

- **Unified Settings workspace:** 8/8 waves complete; automated, adversarial, accessibility, signed-build, and user-driven checks passed.
- **Send Keystroke:** Complete; automated coverage and signed live verification passed.
- **Ring UI:** Complete and live-verified.
- **Ring-controls reorganization (Menu/Inner/Middle/Outer tabs + per-ring labels):** 4/4 waves complete; automated, adversarial, signed-build, and user-driven checks passed.
- **HUD actions:** Window snapping and keystroke delivery work; App Switcher v1 is complete and signed-live verified, including MRU order and rapid re-point safety; menu-bar mirror, system toggles, and screenshots remain.
- **HUD Motion v1:** 5/5 waves complete; automated checks and independent review passed, with overall signed-live acceptance from the user.
- **HUD Opening Styles:** 7/7 tasks complete and signed-live verified on the supported BetterMouse-to-keyboard route. VoiceOver, direct MousePlus mouse triggering and the broad device/geometry performance matrix are deferred before release and remain untested.
- **App-specific HUDs:** 5/5 implementation waves and signed-live Finder/Global acceptance complete on the supported BetterMouse-to-keyboard route.
- **Trigger backend:** Keyboard and standard mouse paths work (the mouse trigger button is consumed, not passed to other apps); advanced Logitech HID++ support remains undecided. Three-finger trackpad tap implemented and verified headless (Waves 1–5); live checks open.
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
