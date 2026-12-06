# Permission probe checklist (about 5 minutes, on the M1 Max)

MousePlus's own permissions are not touched by any of this. Only the probe app is added and later removed.

1. Build once: run `/Users/sim/ProgrammingProjects/1-macOS/MousePlus/scripts/spikes/three-finger-tap/permission-probe/build.sh` (it only compiles and signs).
2. The app is in this folder (use Go to Folder in Finder with Command-Shift-G):
   `/Users/sim/ProgrammingProjects/1-macOS/MousePlus/scripts/spikes/three-finger-tap/permission-probe/build/`
   The app is `MousePlusPermissionProbe.app`.
3. Open System Settings, Privacy & Security, Accessibility. Click the + button, pick `MousePlusPermissionProbe.app` from the folder above, and switch it on. Grant ONLY Accessibility. Do not add it to Input Monitoring.
4. Double-click `MousePlusPermissionProbe.app`. Nothing appears on screen (no window, no Dock icon).
5. For the next 45 seconds, do a few light three-finger taps on the trackpad. A couple of normal clicks are fine too.
6. After 45 seconds the app quits by itself. The result is in:
   `~/Library/Application Support/MousePlusPermissionProbe/result-<date-time>.json`
   Check the `verdict` line: `gesture-events-received` means Accessibility alone is enough; `created-no-gesture-events` or `tap-not-created` means it is not.
7. Clean up: in Accessibility, select MousePlusPermissionProbe and click the minus button to remove it.
