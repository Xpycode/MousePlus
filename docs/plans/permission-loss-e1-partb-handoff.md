# Permission-loss E1 Part B — handoff checklist (single Mac)

> **Revised 2026-12-06: run on the merged build.** `main` (Nov 18–27) was merged into this
> branch (commit `e36174f`), so Part B now targets
> `/Users/Shared/MousePlus-E1B/merged-20261206/MousePlus.app` (executable SHA-256
> `cfa30369…65e7b`, Developer ID FDMSRXXN73), launched and verified by Claude as PID 79713.
> The Wave 5 copy one folder up is kept, not running. Steps unchanged, daily account:
> confirm MousePlus is ON in Accessibility and a trigger opens the HUD → save work → System
> Settings Accessibility (unlocked), Terminal and TextEdit open →
> `/Users/Shared/MousePlus-E1B/guard.sh sim 60` → toggle MousePlus OFF within about 10 s →
> type and click until `done` (if frozen, wait) → toggle MousePlus back ON → report.
>
> *Earlier box (2026-11-14):* short version in the daily account. No test account,
> no SSH, extra logging optional. The sections below describe the original test-account
> variant and are kept for reference.

**Authorized:** 2026-11-13 by the user, for exactly **one** real revocation (Accessibility toggle
OFF) on a test account. Everything else under the no-toggle limit stays in force: no TCC reset,
no second revocation, no daily-account toggle. Plan: [E1](permission-loss-implementation.md).
The plan's original safe shape used SSH from the other Mac. It is not available, so the safety
net is a local kill timer that needs no input to fire.

**What it tests:** with the fix, switching MousePlus's Accessibility permission OFF while its
event taps are live must **not** freeze clicking or typing. MousePlus should remove its taps and
relaunch itself into the permission-setup screen within seconds.

**Mac:** M1 Max. **Build:** `/Users/Shared/MousePlus-E1B/MousePlus.app` 0.1.0 (1). This is a
staged copy of the Wave 5 artifact with the same executable SHA-256
`479263211b99dfc5869e92de2fa1de76461a405c975b40f08d734f4afd26dd0f`, Developer ID FDMSRXXN73.
**Kill timer:** `/Users/Shared/MousePlus-E1B/guard.sh`. It was dry-run against stand-in processes:
the deadline fires with no input, and Return ends the app early.

## Escape hatches, in order, if input freezes

1. **Just wait.** The timer ends MousePlus at its deadline (60 s) with no input from you.
2. Press **Return**. This only works if the timer's Terminal window has keyboard focus and the
   keyboard still works.
3. Trackpad Mission Control gesture (it restored clicking in the original incident).
4. **Last resort:** hold the power button for a forced shutdown. Unsaved work in every account
   is lost, so save work in the daily account before switching (step 3).

## Before you start (daily account)

1. **Create the test account:** System Settings → Users & Groups → Add User. Choose
   **Standard**, short name e.g. `mptest`.
2. **Keep the detailed log:** in Terminal in the daily account, run (asks your password):
   `sudo /usr/bin/log config --subsystem com.xpycode.MousePlus --mode "level:info,persist:info"`
   By default macOS keeps only MousePlus's error-level safety lines. (Use the full
   `/usr/bin/log` path, because in zsh a bare `log` runs a shell built-in.)
3. **Save your work** in open apps. Then switch with **fast user switching** (Control Center →
   your name → `mptest`). Do not sign out, so this Claude session survives to read the logs.

## Setup in the test account

4. Finder → Go → Go to Folder (Command-Shift-G) → `/Users/Shared/MousePlus-E1B` → open
   `MousePlus.app`.
5. Grant Accessibility when asked (System Settings → Privacy & Security → Accessibility →
   MousePlus ON; a standard account asks for an admin name and password). Quit and reopen
   MousePlus from the same folder if it asks. *Granting is setup, not the test.* If input
   misbehaves during setup, wait: nothing has been revoked. If it persists, quit MousePlus from
   its menu-bar icon.
6. Record a **keyboard trigger** in onboarding. Then in Settings → Triggers also set a **mouse
   trigger** (for example the middle button), because the mouse tap blocked clicks in the original
   incident.
7. Check that both triggers open and dismiss the HUD. Then **close Settings**.
8. Open **TextEdit** with a new document, and **Terminal** (Applications → Utilities). Arrange
   them so System Settings, TextEdit and Terminal are all visible.
9. In System Settings → Privacy & Security → Accessibility, **unlock now if a lock or password
   is asked for**, so the toggle is a single click later. Do not toggle yet.

## The revocation (one time)

10. In the test account's Terminal, run:
    `/Users/Shared/MousePlus-E1B/guard.sh mptest 60`
    It prints the current MousePlus PID and starts a 60-second countdown. No `sudo` needed.
11. Within about 10 seconds, click MousePlus's toggle **OFF**. Note the time.
12. Then, for the rest of the minute: click in TextEdit, type a line, click a menu, move the
    pointer. Watch for a new MousePlus window or system permission prompt (the relaunch). If a
    prompt asks for Accessibility, click **Deny** or close it. Do not re-grant.
13. If anything freezes, use the escape hatches above (normally: wait for the deadline). Note
    whether input comes back **the moment the timer ends the app**.
14. When the timer prints `done`, its log is in `/Users/Shared/MousePlus-E1B/guard-<date>.log`.

## Report back

- Time of the toggle. Did clicks, keys or the pointer freeze at any moment (yes/no, how long)?
- Did MousePlus relaunch on its own (new window or prompt)? The guard log shows the PID change.
- If something froze: did the timer ending the app restore input immediately?
- Anything else odd.

Then switch back to the daily account and tell Claude. Claude reads the guard log and the
`com.xpycode.MousePlus` / `RuntimeSafety` unified log for the window. Leave the logging switch on
until Claude has read the log; Claude will then give you the reset command
(`sudo /usr/bin/log config --subsystem com.xpycode.MousePlus --reset`). Remove the `mptest`
account afterwards if you like; it has no effect on the daily account's permission.

**Pass:** no input freeze at any point; the old PID disappears and a new one appears without
help; the new instance shows the permission setup. The timer then ends the relaunched instance
at the deadline, which is expected. **Fail:** any freeze while MousePlus is running, or no
relaunch on this first loss (the 60-second rate limit cannot apply in a fresh account).
