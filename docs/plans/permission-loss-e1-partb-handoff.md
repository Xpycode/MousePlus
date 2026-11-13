# Permission-loss E1 Part B — handoff checklist

**Authorized:** 2026-11-13 by the user, for exactly **one** real revocation (Accessibility toggle
OFF) on a test account. Everything else under the no-toggle limit stays in force: no TCC reset,
no second revocation, no daily-account toggle. Plan: [E1](permission-loss-implementation.md).

**What it tests:** with the fix, switching MousePlus's Accessibility permission OFF while its
event taps are live must **not** freeze clicking or typing. MousePlus should remove its taps and
relaunch itself into the permission-setup screen within seconds.

**Mac:** M1 Max (`M1-Max.local`). **Build:** `/Users/Shared/MousePlus-E1B/MousePlus.app`
0.1.0 (1). This is a staged copy of the Wave 5 artifact with the same executable SHA-256
`479263211b99dfc5869e92de2fa1de76461a405c975b40f08d734f4afd26dd0f`, Developer ID FDMSRXXN73.
**Kill timer:** `/Users/Shared/MousePlus-E1B/guard.sh`. It was dry-run against stand-in processes;
both the deadline and early-Return paths end the process.

## Before you start (daily account)

1. **Create the test account:** System Settings → Users & Groups → Add User. Choose
   **Standard**, short name e.g. `mptest`. Do not make it an administrator.
2. **SSH from the other Mac:** open Terminal there and run `ssh sim@M1-Max.local`. SSH on this
   Mac admits administrators only, so log in as `sim`. Then run `sudo -v` once so sudo will not
   ask for a password at a bad moment. Keep this window open for the whole test.
   In the same window, make macOS keep MousePlus's info-level safety log (by default only its
   error lines are stored):
   `sudo /usr/bin/log config --subsystem com.xpycode.MousePlus --mode "level:info,persist:info"`
   (Use the full `/usr/bin/log` path. In zsh, a bare `log` runs a shell built-in instead.)
3. Leave the daily account signed in. Switch with **fast user switching** (Control Center → your
   name → `mptest`), so this Claude session survives to read the logs afterwards.

## Setup in the test account

4. Finder → Go → Go to Folder (Command-Shift-G) → `/Users/Shared/MousePlus-E1B` → open
   `MousePlus.app`.
5. Grant Accessibility when asked (System Settings → Privacy & Security → Accessibility → MousePlus
   ON). Quit and reopen MousePlus from the same folder if it asks. *Granting is setup, not the test.*
   If input misbehaves during setup, run `sudo pkill -u mptest -x MousePlus` in the SSH window.
6. Record a **keyboard trigger** in onboarding. Then in Settings → Triggers also set a **mouse
   trigger** (for example the middle button), because the mouse tap blocked clicks in the original
   incident.
7. Check that both triggers open and dismiss the HUD. Then **close Settings**.
8. Open TextEdit with a new document, for typing checks.
9. Open System Settings → Privacy & Security → Accessibility. **If a lock or password is asked
   for, unlock it now**, so the toggle is a single click later. Do not toggle yet.

## The revocation (one time)

10. In the SSH window: `sudo /Users/Shared/MousePlus-E1B/guard.sh mptest 90`.
    It prints the current MousePlus PID and starts a 90-second countdown.
11. In the test account, within about 10 seconds: **toggle MousePlus OFF**. Note the time.
12. Then, for the rest of the 90 seconds: click in TextEdit, type a line, click a menu, move the
    pointer. Watch for a new MousePlus window or system permission prompt (the relaunch). If a
    prompt asks for Accessibility, click **Deny** or close it. Do not re-grant.
13. If clicking or typing stops working, press **Return** in the SSH window to end MousePlus at
    once. Note whether input comes back **the moment it ends**. If not, try a trackpad gesture
    (Mission Control) and note that too.
14. Let the timer finish, or press Return once you're done observing. The log is written to
    `/Users/Shared/MousePlus-E1B/guard-<date>.log`.

## Report back

- Time of the toggle. Did clicks, keys or the pointer freeze at any moment (yes/no, how long)?
- Did MousePlus relaunch on its own (new window or prompt)? The guard log shows the PID change.
- If something froze: did ending the app restore input immediately?
- Anything else odd.

Then switch back to the daily account and tell Claude. Leave the logging switch on until Claude
has read the log; Claude will then give you the reset command
(`sudo /usr/bin/log config --subsystem com.xpycode.MousePlus --reset`). Claude reads the guard log and the
`com.xpycode.MousePlus` / `RuntimeSafety` unified log for the window. Remove the `mptest`
account afterwards if you like; it has no effect on the daily account's permission.

**Pass:** no input freeze at any point; the old PID disappears and a new one appears without
help; the new instance shows the permission setup. **Fail:** any freeze while MousePlus is
running, or no relaunch on this first loss (the 60-second rate limit cannot apply in a fresh
account).
