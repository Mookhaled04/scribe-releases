#!/bin/bash
# The Mac UI tests, run on the installed app through its real windows:
#   onboarding  sign in, then First Light: setup, the practice call and its notes, speech files downloaded
#   call        Start meeting in the overlay with a recorded two-person call, then the transcript
#   settings    every Settings page, Recording > Detect meeting calls (the meeting apps' icons) included
#   model       Settings > Transcript > Speech model: switch to the other model; its download runs
#               from the menu and the top bar pill says when it is ready
#   relaunch    quit Scribe, open it again, and the Space comes back
# Each step keeps a screenshot and the Accessibility tree (every labelled element on screen).
# Usage: ui_test.sh onboarding|call|settings|model|relaunch   (env: APP EXE OUT DESK DATA)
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
# Scribe's Space in front, then its Settings
space() { open "$APP"; sleep 4; }
settings() { space; press 'Settings' 30 open-settings; }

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
  before="$(ls "$DATA"/meetings/*/outputs/transcript.md 2>/dev/null | wc -l | tr -d ' ')"
  if ! "$DESK" has 'Start meeting' 10 > /dev/null; then "$DESK" key 4 cmd,shift; sleep 3; fi
  shot 20-overlay
  press 'Start meeting' 60 start || exit 1
  # the first recording asks once; later ones start straight away
  if [ "$before" = 0 ]; then press 'I understand, start' 30 consent || exit 1; else optional 'I understand, start' 10; fi
  sleep 10; shot 21-call-starting
  for t in 20 35 50; do sleep 15; shot "22-call-${t}s"; done
  # the recorded call ends by itself; wait for its transcript
  for i in $(seq 1 120); do
    [ "$(ls "$DATA"/meetings/*/outputs/transcript.md 2>/dev/null | wc -l | tr -d ' ')" -gt "$before" ] && break; sleep 5
  done
  if [ "$(ls "$DATA"/meetings/*/outputs/transcript.md 2>/dev/null | wc -l | tr -d ' ')" -le "$before" ]; then
    log 'FAILED: no new transcript within 10 minutes'; shot fail-no-transcript; exit 1
  fi
  sleep 5; shot 23-after-call
  open "$APP"; sleep 6; shot 24-space-after-call
  log 'CALL FINISHED'
  ;;
settings)
  settings || exit 1
  sleep 3; shot 30-settings
  failed=0
  for row in Appearance Recording Notifications Transcript Summary Privacy Storage Vision 'Wake word' People Projects Calendar Connectors About; do
    name="$(echo "$row" | tr ' A-Z' '-a-z')"
    if press "$row" 20 "settings-$name"; then sleep 3; shot "31-settings-$name"
    else case "$row" in Recording|Transcript|Storage|About) failed=1 ;; esac; fi
    # Recording holds Detect meeting calls: the meeting apps with their icons (Zoom, Teams, Slack and
    # Discord are installed on this runner; reading their icons quit 0.5.0-daybreak.1 at launch)
    if [ "$row" = Recording ]; then
      if press 'Detect meeting calls*' 20 detect; then sleep 4; shot 32-detect-meeting-calls; else failed=1; fi
    fi
  done
  [ "$failed" = 0 ] || exit 1
  log 'SETTINGS PASSED'
  ;;
model)
  settings || exit 1
  press 'Transcript' 20 transcript || exit 1
  waitfor 'Speech model' 30 speech-model || exit 1
  sleep 2; shot 40-speech-model
  # the picker's button is named by the chosen model; switch to the other one
  if grep -q -E 'button.*(^|[^A-Za-z])Nano([^A-Za-z]|$)' "$OUT/tree/40-speech-model.txt"; then cur=Nano; want=Standard; else cur=Standard; want=Nano; fi
  log "speech model now $cur, switching to $want"
  echo "$want" > "$OUT/model-wanted.txt"
  press "$cur" 20 open-model-menu || exit 1
  sleep 2; shot 41-model-menu
  press "$want*" 20 pick-model || exit 1
  # a less accurate model asks first
  optional "Use $want" 10
  sleep 5; shot 42-model-downloading
  # the download shows in the top bar beside the menu, then says when it is ready
  if ! waitfor 'New speech model ready*|Speech model download stopped' 1800 model-download; then exit 1; fi
  shot 43-model-done
  if "$DESK" has 'Speech model download stopped' 2 > /dev/null; then log "FAILED: the $want download stopped"; exit 1; fi
  press Transcript 20 transcript-again; sleep 3; shot 44-model-in-place
  # both models are on the computer now: neither row offers a download (its size) any more
  press "$want" 20 reopen-model-menu || exit 1
  sleep 2; shot 45-both-models
  if grep -E '(Nano|Standard)' "$OUT/tree/45-both-models.txt" | grep -q -E '[0-9.]+ (GB|MB)'; then
    log 'FAILED: a speech model still shows a download'; grep -E '(Nano|Standard)' "$OUT/tree/45-both-models.txt" | tee -a "$OUT/ui-$phase.log"; exit 1
  fi
  "$DESK" key 53; sleep 1
  log 'BOTH SPEECH MODELS DOWNLOADED'
  log "MODEL SWITCHED TO $want"
  ;;
relaunch)
  osascript -e 'tell application id "com.meetscribe.hud" to quit' 2>/dev/null
  for i in $(seq 1 60); do ps -axo command | grep -F "$EXE" | grep -v -e grep -e '--type=' > /dev/null || break; sleep 1; done
  if ps -axo command | grep -F "$EXE" | grep -v -e grep -e '--type=' > /dev/null; then log 'FAILED: Scribe did not quit within 60 s'; shot fail-quit; exit 1; fi
  log 'quit'
  sleep 3
  # the same test cloud and recorded call as the first launch
  SCRIBE_CLOUD_URL="$CLOUD_URL" SCRIBE_REPLAY_DIR="$CALL_DIR" nohup "$EXE" --force-renderer-accessibility >> "$OUT/app.stdout.txt" 2>&1 &
  sleep 8
  space
  waitfor 'Settings' 120 space-after-relaunch || exit 1
  sleep 4; shot 50-after-relaunch
  log 'RELAUNCH PASSED'
  ;;
esac
