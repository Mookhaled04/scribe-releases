#!/bin/bash
# The two Mac UI tests, run on the installed app through its real windows:
#   onboarding  sign in, then First Light: setup, the practice call and its notes, speech files downloaded
#   call        Start meeting in the overlay with a recorded two-person call, then the transcript
# Each step keeps a screenshot and the Accessibility tree (every labelled element on screen).
# Usage: ui_test.sh onboarding|call      (env: APP OUT DESK)
set -u
phase="$1"
mkdir -p "$OUT/shots" "$OUT/tree"
log() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$OUT/ui-$phase.log"; }
shot() {
  screencapture -x "$OUT/shots/$1.png"
  "$DESK" tree "$OUT/tree/$1.txt"
  "$DESK" diag > "$OUT/tree/$1.diag.txt" 2>&1
  log "shot $1"
}
press() { # press <label> <seconds> <step name>
  if out="$("$DESK" press "$1" "$2")"; then log "$out"; return 0; fi
  log "FAILED: no '$1' within $2 s ($3)"; shot "fail-$3"; return 1
}
waitfor() { # waitfor <label> <seconds> <step name>
  if out="$("$DESK" has "$1" "$2")"; then log "$out"; return 0; fi
  log "FAILED: '$1' did not appear within $2 s ($3)"; shot "fail-$3"; return 1
}
optional() { "$DESK" press "$1" "$2" > /dev/null 2>&1 && log "pressed optional '$1'"; return 0; }

case "$phase" in
onboarding)
  "$DESK" diag | tee "$OUT/tree/00-start.diag.txt"
  waitfor 'Sign in' 90 welcome || exit 1
  shot 01-welcome
  press 'Sign in' 10 sign-in || exit 1
  # the test sign-in answers in the browser; close it so Scribe is in front again
  sleep 8; osascript -e 'quit app "Safari"' 2>/dev/null; sleep 2; open "$APP"
  # First Light since 0.4.0: one setup step (speech files and mic), then Ready
  waitfor 'Download and continue*' 120 first-light || exit 1
  shot 02-first-light
  # no microphone on the runner: the check reports what it found, and the step goes on without it
  optional 'Listen' 10
  sleep 6; shot 03-mic-check
  press 'Download and continue*' 30 download || exit 1
  waitfor 'You’re ready.|You'"'"'re ready.' 60 ready || exit 1
  sleep 3; shot 04-ready
  # the practice call is optional in the app; here it shows the overlay at work
  press 'Try a practice call' 30 practice || exit 1
  sleep 3; shot 05-practice
  # Try a practice call starts playing it; Play the sample call shows only on a replay
  optional 'Play the sample call' 5
  sleep 15; shot 06-practice-playing
  # your line: "I'm ready" listens; with no microphone it hears nothing and offers "Skip my turn"
  press 'I’m ready|I'"'"'m ready' 180 your-turn || exit 1
  sleep 3; shot 07-practice-your-turn
  press 'Skip my turn' 60 skip-turn || exit 1
  sleep 4; shot 08-turn-skipped
  press 'Ask*' 120 ask || exit 1
  sleep 12; shot 09-practice-answer
  press 'End the call' 120 end-practice || exit 1
  waitfor 'Your notes are ready.' 90 notes || exit 1
  sleep 4; shot 10-notes
  press 'Continue' 60 notes-continue || exit 1
  # the speech files download in the background; "Start your first call" shows once they are in
  waitfor 'Start your first call' 1500 download-done || exit 1
  sleep 3; shot 11-ready
  press 'Open Space' 30 open-space || exit 1
  sleep 8; shot 12-space
  log 'ONBOARDING PASSED'
  ;;
call)
  # the overlay: shown with Cmd+Shift+H if it is hidden
  if ! "$DESK" has 'Start meeting' 10 > /dev/null; then "$DESK" key 4 cmd,shift; sleep 3; fi
  shot 20-overlay
  press 'Start meeting' 60 start || exit 1
  # the first recording asks once to confirm the people in the call know it is recorded
  press 'I understand, start' 30 consent || exit 1
  sleep 10; shot 21-call-starting
  for t in 20 35 50; do sleep 15; shot "22-call-${t}s"; done
  # the recorded call ends by itself; wait for its transcript
  for i in $(seq 1 60); do ls "$DATA"/meetings/*/outputs/transcript.md > /dev/null 2>&1 && break; sleep 5; done
  sleep 5; shot 23-after-call
  open "$APP"; sleep 6; shot 24-space-after-call
  log 'CALL FINISHED'
  ;;
esac
