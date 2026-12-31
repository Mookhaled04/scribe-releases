#!/bin/bash
# One launch of the installed Scribe, recorded: launch.sh <name> <open|exec>
# open = through Launch Services, as Finder, Launchpad and the Dock do (Gatekeeper decides there);
# exec = its executable straight from the shell.
# Writes $OUT/<name>/: result.txt, watch.json, integrity.log, screenshots, policy.log.
set -u
NAME="$1"; MODE="$2"
D="$OUT/$NAME"; mkdir -p "$D"
LOG="$DATA/logs/debug.log"
OFFSET=$( [ -f "$LOG" ] && stat -f %z "$LOG" || echo 0 )
STOP="$RUNNER_TEMP/stop-$NAME"; rm -f "$STOP"

node .github/mac-install/watch_runtime.js "$APP" "$D/watch.json" "$STOP" > "$D/watch.txt" 2>&1 &
WATCH=$!
sleep 1
T0=$(date +%s)
# `open` waits while Gatekeeper's "could not verify" dialog is up, and nobody answers it here:
# run it in the background and note whether it ever returned
if [ "$MODE" = open ]; then ( open "$APP" 2> "$D/open.stderr.txt"; echo "open returned: exit $?" > "$D/open.txt" ) &
else nohup "$EXE" > "$D/app.stdout.txt" 2>&1 & fi

shot() { screencapture -x "$D/$1.png" 2>/dev/null; }
sleep 5;  shot 05s
sleep 15; shot 20s
# wait for the launch check's verdict (or give up after 90 s)
for i in $(seq 1 70); do
  [ -f "$LOG" ] && tail -c +$((OFFSET + 1)) "$LOG" | grep -q 'ENGINE_INTEGRITY' && break
  sleep 1
done
sleep 5; shot after-verdict

# Scribe's own processes only (not open(1) waiting on a dialog)
PROCS="$(ps -axo pid,command | grep 'Scribe.app/Contents/' | grep -v -e grep -e launch.sh -e watch_runtime)"
echo "$PROCS" > "$D/processes.txt"
touch "$STOP"; wait $WATCH 2>/dev/null

[ -f "$LOG" ] && tail -c +$((OFFSET + 1)) "$LOG" > "$D/debug.log"
grep -E 'ENGINE_INTEGRITY|INTEGRITY|BOOTING|APP_PATHS|SINGLE_INSTANCE' "$D/debug.log" 2> /dev/null | cut -c1-600 > "$D/integrity.log"
grep -o '"integrityCheck":{[^}]*}' "$D/debug.log" 2> /dev/null | head -1 >> "$D/integrity.log"
# the security log, bounded: log show can take minutes on a busy runner
( log show --start "$(date -r "$T0" '+%Y-%m-%d %H:%M:%S')" --style compact \
  --predicate 'process == "syspolicyd" OR eventMessage CONTAINS[c] "translocat" OR eventMessage CONTAINS[c] "quarantine"' \
  2> /dev/null | grep -i -E 'scribe|translocat|quarantin|assess|reject|allow' | head -200 > "$D/policy.log" ) &
LOGPID=$!
for i in $(seq 1 60); do kill -0 $LOGPID 2> /dev/null || break; sleep 1; done
kill $LOGPID 2> /dev/null

{
  echo "mode: $MODE"
  [ "$MODE" = open ] && echo "open: $(cat "$D/open.txt" 2> /dev/null || echo 'still waiting (a dialog is up)')"
  if [ -n "$PROCS" ]; then echo 'running: yes'; else echo 'running: no'; fi
  if echo "$PROCS" | grep -q AppTranslocation; then echo 'translocated: yes'; else echo 'translocated: no'; fi
  echo "main process: $(echo "$PROCS" | grep -v -- '--type=' | head -1 | cut -c1-200)"
  echo "integrity: $(grep ENGINE_INTEGRITY "$D/integrity.log" | tail -1 | cut -c1-300)"
  echo "check timing: $(grep -o '"integrityCheck":{[^}]*}' "$D/integrity.log" | head -1)"
  echo "files that moved while it started: $(cat "$D/watch.txt" | tail -1 | cut -c1-400)"
  echo "policy lines: $(wc -l < "$D/policy.log" | tr -d ' ')"
} | tee "$D/result.txt"

# quit every Scribe process, wherever it ran from
pkill -f 'Scribe.app/Contents' 2> /dev/null
for i in $(seq 1 20); do pgrep -f 'Scribe.app/Contents' > /dev/null || break; sleep 0.5; done
pkill -9 -f 'Scribe.app/Contents' 2> /dev/null
# close Gatekeeper's dialog if one is up, and any open(1) still waiting on it
pkill -f "open $APP" 2> /dev/null
osascript -e 'tell application "System Events" to key code 53' 2> /dev/null
sleep 2
exit 0
