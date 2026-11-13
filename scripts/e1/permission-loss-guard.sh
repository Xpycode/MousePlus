#!/bin/bash
# MousePlus permission-loss E1 Part B: kill timer.
# Run in Terminal in the test account, right BEFORE the toggle:
#   /Users/Shared/MousePlus-E1B/guard.sh <test-account-short-name> [seconds]
# (Needs sudo only when ending another account's app.)
# Logs MousePlus PIDs for that account every second (a relaunch shows as a PID change).
# Ends the app at the deadline, or immediately when you press Return.
set -u
TARGET=${1:?usage: guard.sh <test-account-short-name> [seconds]}
LIMIT=${2:-90}
id "$TARGET" >/dev/null 2>&1 || { echo "no such account: $TARGET"; exit 1; }
LOG=/Users/Shared/MousePlus-E1B/guard-$(date +%Y%m%d-%H%M%S).log

say() { echo "$(date '+%H:%M:%S') $*" | tee -a "$LOG"; }
pids() { pgrep -u "$TARGET" -x MousePlus | tr '\n' ' ' | sed 's/ $//'; }

say "armed for $TARGET, deadline ${LIMIT}s. Toggle MousePlus OFF now. The app is ended at the deadline (or press Return in this window)."
start=$(date +%s); last="__start__"
while :; do
    cur=$(pids)
    if [ "$cur" != "$last" ]; then say "MousePlus PIDs: ${cur:-none}"; last=$cur; fi
    if [ $(( $(date +%s) - start )) -ge "$LIMIT" ]; then say "deadline reached"; break; fi
    if [ -t 0 ]; then
        if read -t 1 -r _; then say "Return pressed: ending now"; break; fi
    else
        sleep 1
    fi
done

victims=$(pids)
if [ -n "$victims" ]; then
    pkill -TERM -u "$TARGET" -x MousePlus; say "sent TERM to $victims"
    for _ in 1 2 3 4; do [ -z "$(pids)" ] && break; sleep 0.5; done
    if [ -n "$(pids)" ]; then pkill -KILL -u "$TARGET" -x MousePlus; say "still alive after 2 s: sent KILL"; fi
fi
sleep 1
say "after end: MousePlus PIDs: $(pids || true)"
say "done. Note whether input recovered the moment the app ended. Log: $LOG"
chmod a+r "$LOG"
