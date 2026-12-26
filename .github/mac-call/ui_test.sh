#!/bin/bash
# The Mac UI tests, run on the installed app through its real windows:
#   onboarding  sign in, then the first run: name to voice, what a Mac asks, your first call, writing by talking
#   call        Start meeting in the overlay with a recorded two-person call, then the transcript
#   settings    every Settings page, Recording > Detect meeting calls (the meeting apps' icons) included
#   model       Settings > Transcript > Speech model: switch to the other model; its download runs
#               from the menu and the top bar pill says when it is ready
#   relaunch    quit Scribe, open it again, and the Space comes back
# Each step keeps a screenshot and the Accessibility tree (every labelled element on screen).
#   share       Hide from screen share: is the overlay in a ScreenCaptureKit capture with it on?
#   permissions a real recording: the microphone and screen/audio prompts a new user sees
#   realcall    the test call through a virtual microphone and the speakers, recorded the real way
#   detect      meeting detection switched on; a Zoom call starts; Scribe offers to record
# Usage: ui_test.sh <phase>   (env: APP EXE OUT DESK DATA SHOT PY TOOLS CALL_DIR CLOUD_URL)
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
# after a miss: what Scribe had on screen instead, in the log (buttons first)
onscreen() {
  log "on screen instead:"
  { grep -E '^AXButton|^AXMenuItem|^AXPopUpButton|^AXCheckBox|^AXRadioButton' "$OUT/tree/fail-$1.txt"; grep -v -E '^AXButton|^AXMenuItem|^AXPopUpButton|^AXCheckBox|^AXRadioButton' "$OUT/tree/fail-$1.txt"; } 2>/dev/null     | head -80 | sed 's/^/    /' | tee -a "$OUT/ui-$phase.log"
}
press() { # press <label> <seconds> <step name>
  if out="$("$DESK" press "$1" "$2")"; then log "$out"; return 0; fi
  log "FAILED: no '$1' within $2 s ($3)"; shot "fail-$3"; onscreen "$3"; return 1
}
waitfor() { # waitfor <label> <seconds> <step name>
  if out="$("$DESK" has "$1" "$2")"; then log "$out"; return 0; fi
  log "FAILED: '$1' did not appear within $2 s ($3)"; shot "fail-$3"; onscreen "$3"; return 1
}
optional() { "$DESK" press "$1" "$2" > /dev/null 2>&1 && log "pressed optional '$1'"; return 0; }
# a macOS permission prompt, if one comes up: keep a screenshot and its text, then press Allow (as a
# person would). Prompts with no Allow (Screen Recording sends you to System Settings) are recorded.
sysallow() {
  # macOS's own prompts only: a browser's Allow is never one of them
  export DESK_SKIP=com.apple.Safari
  if "$DESK" syshas 'Allow|OK|Open System Settings|Don’t Allow|Don'"'"'t Allow' "${2:-15}" > /dev/null 2>&1; then
    shot "perm-$1"; "$DESK" systree > "$OUT/tree/perm-$1.system.txt" 2>&1
    # prompts can stack (the microphone, then system audio): answer each one until none is left
    local k pressed=0
    for k in 1 2 3 4; do
      if out="$("$DESK" syspress 'Allow|OK' 5)"; then
        pressed=$((pressed + 1)); log "permission prompt ($1, $k): $out"; sleep 2
        "$DESK" syshas 'Allow|OK' 3 > /dev/null 2>&1 || break
        shot "perm-$1-$((k + 1))"; "$DESK" systree > "$OUT/tree/perm-$1-$((k + 1)).system.txt" 2>&1
      else break; fi
    done
    # which app each prompt named ("Scribe" would like…): the prompt text from macOS's own windows
    if [ "$pressed" -gt 0 ]; then echo "$1: allowed $pressed prompt(s): $(grep -h 'would like' "$OUT"/tree/perm-$1*.system.txt 2>/dev/null | cut -f2 | sort -u | paste -sd ' ' -)" >> "$OUT/permissions.txt"
    else log "permission prompt ($1) has no Allow button"; echo "$1: prompt without Allow ($(grep -o -E 'Open System Settings|Deny' "$OUT/tree/perm-$1.system.txt" | head -1))" >> "$OUT/permissions.txt"; fi
  else log "no permission prompt ($1)"; echo "$1: no prompt" >> "$OUT/permissions.txt"; fi
}
quit_app() {
  osascript -e 'tell application id "com.meetscribe.hud" to quit' 2>/dev/null
  for i in $(seq 1 60); do ps -axo command | grep -F "$EXE" | grep -v -e grep -e '--type=' > /dev/null || return 0; sleep 1; done
  log 'FAILED: Scribe did not quit within 60 s'; shot fail-quit; return 1
}
transcripts() { ls "$DATA"/meetings/*/outputs/transcript.md 2>/dev/null | wc -l | tr -d ' '; }
# the overlay as a person finds it: open already, folded to the island at the top (click it), or
# hidden (⇧⌘H). ⇧⌘H on the folded island hides it instead, so the island is clicked first.
overlay() {
  local try xy
  "$DESK" has 'Start meeting|End meeting' 4 > /dev/null 2>&1 && return 0
  for try in 1 2 3; do
    "$DESK" tree > "$OUT/tree/overlay-find.txt" 2>/dev/null
    xy="$(awk -F'	' '$2 == "Scribe, collapsed" {split($3, r, " "); printf "%d %d", r[1] + r[3] / 2, r[2] + r[4] / 2; exit}' "$OUT/tree/overlay-find.txt")"
    if [ -n "$xy" ]; then "$DESK" click $xy; log "opened the folded overlay at $xy"; sleep 2
    else "$DESK" key 4 cmd,shift; sleep 3; fi
    "$DESK" has 'Start meeting|End meeting' 6 > /dev/null 2>&1 && return 0
  done
  return 1
}
# the consent card slides up after Start meeting: let it settle before pressing (a click 1 s in
# landed where the button had been), then make sure the call started, pressing again if needed
consent() { # consent <required 0|1>
  local i
  for i in 1 2 3; do
    "$DESK" has 'I understand, start' 4 > /dev/null 2>&1 || break
    sleep 1.5; "$DESK" press 'I understand, start' 3 > /dev/null 2>&1 && log "pressed 'I understand, start' (try $i)"
    sleep 2
  done
  if "$DESK" has 'I understand, start' 2 > /dev/null 2>&1; then log "FAILED: the consent card is still open"; shot fail-consent; return 1; fi
  "$DESK" has 'End meeting|End' 20 > /dev/null 2>&1 && return 0
  [ "$1" = 1 ] && { log "FAILED: the call did not start"; shot fail-call-start; return 1; }
  return 0
}
# Scribe's Space in front, then its Settings
space() { open "$APP"; sleep 4; }
# the overlay panel stays open after a call and covers the right half of the Space: fold it to the
# island first, as a person would before working in Settings
settings() { "$DESK" press Minimize 3 > /dev/null 2>&1 && sleep 1; space; press 'Settings' 30 open-settings; }

case "$phase" in
onboarding)
  "$DESK" diag | tee "$OUT/tree/00-start.diag.txt"
  waitfor 'Sign in' 90 welcome || exit 1
  shot 01-welcome
  press 'Sign in' 10 sign-in || exit 1
  # the test sign-in answers in the browser. Safari's first launch on a fresh Mac can take longer
  # than a fixed wait (it was closed too early once and sign-in never finished): wait for Scribe to
  # leave the sign-in screen, and press Open it again if the browser stalls, as a person would
  signed=0
  for try in 1 2 3; do
    # Safari asks "Do you want to allow this website to open Scribe?": a person presses Allow
    DESK_ONLY=com.apple.Safari "$DESK" syspress 'Allow' 30 > /dev/null 2>&1 && log 'allowed the browser to open Scribe'
    if "$DESK" has 'What should Scribe call you?' 60 > /dev/null 2>&1; then signed=1; break; fi
    log "sign-in not finished after try $try"; shot "sign-in-wait-$try"
    osascript -e 'quit app "Safari"' 2>/dev/null; sleep 2; open "$APP"; sleep 2
    "$DESK" has 'What should Scribe call you?' 5 > /dev/null 2>&1 && { signed=1; break; }
    optional 'Open it again' 10
  done
  # a sheet left open stops a polite quit; make sure the browser is gone
  osascript -e 'quit app "Safari"' 2>/dev/null; sleep 2; killall Safari 2>/dev/null; open "$APP"

  # The first run since 0.5.0-daybreak.3: your name, face, languages and calls, then your voice. The
  # test speaks into the virtual microphone, so Scribe hears real words.
  V="$OUT/voice"; mkdir -p "$V"
  line() { say -o "$V/$1.wav" --file-format=WAVE --data-format=LEI16@48000 "$2"; }
  line hi 'Hi Scribe, good morning.'
  line call 'I have to send the new prices to Mona before Friday.'
  line write 'Hello Mona, here are the new prices.'
  speak() { AUDIODEV="BlackHole 2ch" play -q "$V/$1.wav" pad 0.3 0.6 > "$OUT/play-$1.log" 2>&1; }

  waitfor 'What should Scribe call you?' 30 name || exit 1
  sleep 2; shot 02-name
  press 'Your name' 10 name-field || exit 1
  sleep 1; osascript -e 'tell application "System Events" to keystroke "a" using command down' -e 'tell application "System Events" to keystroke "Nour"'
  # the speech files come beside it: Pause and Resume, then all of them, so the call has words
  if "$DESK" press 'Pause' 20 > /dev/null 2>&1; then
    sleep 3; shot 03-files-paused; press 'Resume' 20 files-resume || exit 1
    sleep 4; shot 04-files-going-on
  else log 'no Pause button: the speech files were quicker'; fi
  # its words sit inside a progress bar, which Accessibility reads as one: done is when Pause has gone
  for i in $(seq 1 150); do "$DESK" has 'Pause|Resume|Try again' 1 > /dev/null 2>&1 || break; sleep 9; done
  if "$DESK" has 'Pause|Resume|Try again' 1 > /dev/null 2>&1; then log 'FAILED: the speech files did not finish'; shot fail-speech-files; exit 1; fi
  shot 04-files-ready
  press 'Next' 20 name-next || exit 1
  waitfor 'Is this you?' 20 face || exit 1; sleep 1; press 'Face 3' 10 face-pick; sleep 2; shot 05-face
  press 'That’s me' 10 face-next || exit 1
  waitfor 'What do you speak in your calls?' 20 languages || exit 1; sleep 1; shot 06-languages
  press 'Next' 10 languages-next || exit 1
  waitfor 'What calls do you have?' 20 kinds || exit 1; sleep 2; shot 07-kinds
  press 'Skip' 20 kinds-skip || exit 1

  waitfor 'Now say hi' 20 say-hi || exit 1
  sysallow onboarding-microphone 20       # a new Mac asks once whether Scribe may use the microphone
  if "$DESK" has 'I can’t hear you' 3 > /dev/null 2>&1; then shot 08-mic-blocked; press 'Try again' 10 mic-again; fi
  sleep 3; shot 08-say-hi
  for i in 1 2 3; do speak hi; "$DESK" has 'Next' 12 > /dev/null 2>&1 && break; log "not heard yet (try $i)"; done
  shot 09-heard-you
  press 'Next' 10 hi-next || exit 1

  # what a Mac asks: the sound of the call, and typing into other apps
  if "$DESK" has 'Two things your Mac asks|One thing your Mac asks' 15 > /dev/null 2>&1; then
    sleep 1; shot 10-mac-asks
    press 'Allow' 10 hear-allow || exit 1
    sysallow onboarding-system-audio 15
    if "$DESK" has 'On' 45 > /dev/null 2>&1; then log 'MAC SOUND: heard the two notes, On'; echo 'onboarding sound: On' >> "$OUT/permissions.txt"
    else
      log 'MAC SOUND: not heard'; echo 'onboarding sound: not heard' >> "$OUT/permissions.txt"; shot 11-sound-not-heard
      press 'Open settings' 5 sound-settings && { sleep 5; shot 11-sound-settings; "$DESK" systree > "$OUT/tree/11-sound-settings.system.txt" 2>&1; osascript -e 'quit app "System Settings"' 2>/dev/null; sleep 2; }
    fi
    shot 11-after-sound
    # Accessibility: macOS shows its own card, then the switch is in System Settings
    if "$DESK" has 'Write for you' 3 > /dev/null 2>&1 && press 'Allow' 10 write-allow; then
      sleep 4; shot 12-accessibility-prompt; "$DESK" systree > "$OUT/tree/12-accessibility-prompt.system.txt" 2>&1
      "$DESK" syspress 'Deny|Not Now' 5 > /dev/null 2>&1 && sleep 1
      press 'Open settings' 10 accessibility-settings && { sleep 6; shot 13-accessibility-settings; "$DESK" systree > "$OUT/tree/13-accessibility-settings.system.txt" 2>&1; }
      # which list the button opened, and what Scribe calls it
      log "SETTINGS TITLE: $(osascript -e 'tell application "System Events" to get name of window 1 of process "System Settings"' 2>&1 | head -1)"
      log "SCRIBE SAYS: $("$DESK" tree | grep -o 'Turn on Scribe under[^	]*' | head -1)"
      osascript -e 'quit app "System Settings"' 2>/dev/null
      # the switch needs the owner's password: write what it writes
      DR="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
      printf '%s' "$DR" | csreq -r- -b "$OUT/a.csreq" && HEX="$(xxd -p "$OUT/a.csreq" | tr -d '\n')"
      sudo sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, flags) VALUES ('kTCCServiceAccessibility', 'com.meetscribe.hud', 0, 2, 3, 1, X'$HEX', 0);" 2>&1 | tee -a "$OUT/ui-$phase.log"
      sudo killall tccd 2>/dev/null; killall tccd 2>/dev/null
    fi
    if "$DESK" has 'Next' 20 > /dev/null 2>&1; then log 'MAC PAGE: both on'; shot 14-mac-both; press 'Next' 5 mac-next || exit 1
    else log 'MAC PAGE: gone on without all of it'; shot 14-mac-not-both; press 'Not now' 10 mac-not-now || exit 1; fi
  fi

  # the call: he rings, you answer and talk, he gets it, you end it
  waitfor 'Scribe is calling you' 40 ring || exit 1; sleep 1; shot 15-ring
  press 'Answer' 10 answer || exit 1
  sleep 4; shot 16-call
  for i in 1 2; do speak call; "$DESK" has 'Got it. Press End*' 30 > /dev/null 2>&1 && break; log "no answer yet (try $i)"; done
  waitfor 'Got it. Press End*' 10 got-it || exit 1
  sleep 2; shot 17-got-it
  press 'End' 10 end || exit 1
  waitfor 'Your first call' 30 first-call || exit 1
  sleep 3; shot 18-first-call
  log "FIRST CALL WORDS: $("$DESK" tree | grep -i -m1 'prices' | cut -f2)"
  press 'Play what*' 10 play-first-call; sleep 1; shot 19-first-call-playing; sleep 4

  # writing by talking, in an app that is open
  echo > "$OUT/note.txt"; open -a TextEdit "$OUT/note.txt"; sleep 4
  press 'Write it by talking' 15 write-by-talking || exit 1
  sleep 3; shot 20-apps
  if "$DESK" has 'Pick one to try it in*|Scribe writes in any app*' 5 > /dev/null 2>&1 && press 'TextEdit' 10 pick-textedit; then
    sleep 6; screencapture -x "$OUT/shots/21-away.png"
    log "IN FRONT: $(osascript -e 'tell application "System Events" to get name of first process whose frontmost is true' 2>&1)"
    (sleep 1.2; speak write) & "$DESK" hold 49 alt 6; wait
    sleep 8; screencapture -x "$OUT/shots/22-written.png"
    log "TEXTEDIT: $(osascript -e 'tell application "System Events" to get value of text area 1 of scroll area 1 of window 1 of process "TextEdit"' 2>&1 | head -2)"
    if "$DESK" has 'You wrote that with your voice' 40 > /dev/null 2>&1; then
      sleep 2; shot 23-you-wrote-that; log 'DICTATION IN THE FIRST RUN: worked'
      press 'Next' 10 wrote-next || exit 1
    else log 'DICTATION IN THE FIRST RUN: nothing came back'; shot 23-nothing-written; press 'Later' 10 away-later || exit 1; fi
  else
    log 'no app page (typing is still off)'; optional 'Not now' 3; optional 'Later' 3
  fi
  waitfor 'That is all of it*' 30 last || exit 1; sleep 1; shot 24-last
  press 'Open Scribe' 10 open-scribe || exit 1
  sleep 6; shot 25-home
  osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null
  log 'ONBOARDING PASSED'
  ;;
call)
  # the overlay: shown with Cmd+Shift+H if it is hidden
  before="$(ls "$DATA"/meetings/*/outputs/transcript.md 2>/dev/null | wc -l | tr -d ' ')"
  # Settings (left open by the model switch) can cover it: fold Space first, then open the overlay
  if ! "$DESK" has 'Start meeting' 6 > /dev/null 2>&1; then "$DESK" press Minimize 3 > /dev/null 2>&1 && sleep 1; overlay; fi
  shot 20-overlay
  press 'Start meeting' 60 start || exit 1
  # the first recording asks once; later ones start straight away
  consent 1 || exit 1
  sleep 10; shot 21-call-starting
  for t in 20 35 50; do sleep 15; shot "22-call-${t}s"; done
  # the recorded call ends by itself; wait for its transcript: the final one, or the call's own
  # transcript while the final one waits for Scribe Cloud (the test cloud has no model key)
  got=""
  for i in $(seq 1 120); do
    if [ "$(ls "$DATA"/meetings/*/outputs/transcript.md 2>/dev/null | wc -l | tr -d ' ')" -gt "$before" ]; then got=final; break; fi
    M="$(ls -td "$DATA"/meetings/*/ 2>/dev/null | head -1)"; M="${M%/}"
    if [ -n "$M" ] && [ "$i" -ge 24 ] && [ ! -s "$M/outputs/transcript.md" ] && [ -s "$M/transcripts/live.txt" ]        && grep -q '"cloud_failed"\|"cloud_pending"' "$M/manifest.json" 2>/dev/null; then
      got=live; log 'the final transcript waits for Scribe Cloud; checking the call transcript Scribe shows'; break
    fi
    sleep 5
  done
  [ -n "$got" ] || { log 'FAILED: no new transcript within 10 minutes'; shot fail-no-transcript; exit 1; }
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
      if press 'Manage' 20 detect; then sleep 4; shot 32-detect-meeting-calls; press Recording 10 back-to-recording; else failed=1; fi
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
  # (the tree's role is AXPopUpButton, labelled exactly Nano or Standard)
  cur="$(awk -F'	' '$1 == "AXPopUpButton" && ($2 == "Nano" || $2 == "Standard") {print $2; exit}' "$OUT/tree/40-speech-model.txt")"
  [ -n "$cur" ] || { log 'FAILED: no speech model picker (Nano or Standard) on the page'; shot fail-model-picker; exit 1; }
  if [ "$cur" = Nano ]; then want=Standard; else want=Nano; fi
  log "speech model now $cur, switching to $want"
  echo "$want" > "$OUT/model-wanted.txt"
  press "$cur" 20 open-model-menu || exit 1
  sleep 2; shot 41-model-menu
  press "$want*" 20 pick-model || exit 1
  # a less accurate model asks first
  optional "Use $want" 10
  sleep 5; shot 42-model-downloading
  # The model menu says how the download goes: a size or percent while it runs, then "In use" (the
  # overlay's own notice is folded away with the overlay, so read the menu, as a person in Settings would)
  ready=0
  for i in $(seq 1 120); do
    "$DESK" tree > "$OUT/tree/model-poll.txt" 2>/dev/null
    row="$(awk -F'	' -v w="$want" '$1 == "AXMenuItem" && index($2, w) == 1 {print $2; exit}' "$OUT/tree/model-poll.txt")"
    if [ -z "$row" ]; then "$DESK" press "$want" 5 > /dev/null 2>&1 || "$DESK" press "$cur" 5 > /dev/null 2>&1; sleep 2; continue; fi
    [ $((i % 8)) = 1 ] && log "model menu: $row"
    case "$row" in *"In use"*|*Downloaded*) ready=1; break;; esac
    if "$DESK" has 'Speech model download stopped' 1 > /dev/null 2>&1; then log "FAILED: the $want download stopped"; shot fail-model-stopped; exit 1; fi
    sleep 15
  done
  [ "$ready" = 1 ] || { log "FAILED: $want not ready within 30 minutes ($row)"; shot fail-model-download; exit 1; }
  log "model menu: $row"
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
share)
  # Is the overlay kept out of a screen share? Three captures, each by ScreenCaptureKit (what Zoom,
  # Teams and Meet in Chrome use) and by screencapture: Hide off, Hide on (Cmd+Shift+S), overlay gone
  # (Cmd+Shift+H). share_check.py compares the overlay's windows across them.
  S="$OUT/share"; mkdir -p "$S"
  overlay; sleep 2; shot 60-share-overlay
  cap() { "$SHOT" "$S/$1-sck.png" > "$S/$1-sck.txt" 2>&1; screencapture -x "$S/$1-sc.png"; "$DESK" sharing Scribe > "$S/$1-windows.txt"; log "captured $1: $(cat "$S/$1-sck.txt")"; }
  cap off
  "$DESK" key 1 cmd,shift; sleep 3; shot 61-share-hide-on
  cap on
  "$DESK" key 4 cmd,shift; sleep 3
  cap gone
  "$DESK" key 4 cmd,shift; sleep 2; "$DESK" key 1 cmd,shift; sleep 2; shot 62-share-restored
  # the overlay's windows: on screen with Hide off, gone after Cmd+Shift+H
  cut -f2 "$S/gone-windows.txt" | sort > "$S/gone-ids.txt"
  awk -F'\t' 'NR==FNR{g[$1]=1; next} !($2 in g)' "$S/gone-ids.txt" "$S/off-windows.txt" > "$S/overlay-windows.txt"
  log "overlay windows: $(wc -l < "$S/overlay-windows.txt" | tr -d ' ') ($(cut -f2,4 "$S/overlay-windows.txt" | tr '\n' ' '))"
  log "share state with Hide on: $(cut -f2,4 "$S/on-windows.txt" | tr '\n' ' ')"
  W="$(grep -o 'display [0-9]*' "$S/off-sck.txt" | grep -o '[0-9]*')"
  [ -n "$W" ] || W="$(sips -g pixelWidth "$S/off-sc.png" | awk '/pixelWidth/{print $2}')"
  "$PY" "$TOOLS/share_check.py" ScreenCaptureKit "$S/off-sck.png" "$S/on-sck.png" "$S/gone-sck.png" "$S/overlay-windows.txt" "$W" | tee -a "$OUT/share-result.txt"
  sck=${PIPESTATUS[0]}
  "$PY" "$TOOLS/share_check.py" screencapture "$S/off-sc.png" "$S/on-sc.png" "$S/gone-sc.png" "$S/overlay-windows.txt" "$W" | tee -a "$OUT/share-result.txt"
  log "SHARE CHECK: ScreenCaptureKit exit $sck (0 hidden, 1 visible, 2 inconclusive)"
  exit $sck
  ;;
permissions)
  # A recording through the real microphone and system audio, as a new user's first: what macOS
  # asks, and what Scribe shows. No replay from here on.
  quit_app || exit 1
  sleep 3
  bash "$TOOLS/launch.sh"
  sleep 12; overlay; shot 65-before-real-start
  press 'Start meeting' 60 real-start || exit 1
  consent 0
  sysallow call-microphone 20
  sysallow call-screen-and-audio 20
  sleep 8; shot 66-real-call-first-seconds
  "$DESK" tree "$OUT/tree/66-real-call.txt"
  press 'End meeting' 20 end-1; sleep 1; press 'End meeting' 5 end-2
  sleep 10; shot 67-after-first-real-call
  log 'PERMISSIONS RECORDED'
  ;;
realcall)
  # The test call played into the virtual microphone (BlackHole 2ch: your side) and the speakers
  # (BlackHole 16ch: the other side), recorded the real way: Start meeting, End meeting.
  touch "$OUT/realcall.start"
  overlay; shot 70-real-call-before
  press 'Start meeting' 60 realcall-start || exit 1
  consent 1 || exit 1
  sysallow realcall 8
  sleep 6
  AUDIODEV="BlackHole 2ch" play -q "$CALL_DIR/mic.wav" > "$OUT/play-mic.log" 2>&1 &
  p1=$!
  AUDIODEV="BlackHole 16ch" play -q "$CALL_DIR/system.wav" > "$OUT/play-system.log" 2>&1 &
  p2=$!
  sleep 15; shot 71-real-call-playing
  wait $p1 $p2
  sleep 6; shot 72-real-call-played
  press 'End meeting' 20 realcall-end-1; sleep 1; press 'End meeting' 5 realcall-end-2
  call_s=$(( $(date +%s) - $(stat -f %m "$OUT/realcall.start") ))
  # the call's own folder (Scribe may add it to an open meeting as a part): the newest made since start
  # The transcript a person sees: the final one, or the call's own transcript while the final one
  # waits for Scribe Cloud (the test cloud has no model key, so a Cloud call's final pass waits)
  M=""; T=""
  for i in $(seq 1 120); do
    M="$(find "$DATA/meetings" -mindepth 1 -maxdepth 1 -type d -newer "$OUT/realcall.start" 2>/dev/null | sort | tail -1)"
    if [ -n "$M" ] && [ -s "$M/outputs/transcript.md" ]; then T="$M/outputs/transcript.md"; break; fi
    if [ -n "$M" ] && [ "$i" -ge 24 ] && [ -s "$M/transcripts/live.txt" ] && grep -q '"cloud_failed"\|"cloud_pending"' "$M/manifest.json" 2>/dev/null; then
      T="$M/transcripts/live.txt"; log 'the final transcript waits for Scribe Cloud; checking the call transcript Scribe shows'; break
    fi
    sleep 5
  done
  log "real call folder: ${M:-none}; transcript: ${T:-none}; lines: $(grep -c -E '^\*\*|^\[' "$T" 2>/dev/null || echo 0)"
  # what each side captured, as a person would check by listening: length and loudness of mic and system
  mkdir -p "$OUT/realcall-audio"
  if [ -n "$M" ]; then
    find "$M/audio" -type f -size -60M -exec cp {} "$OUT/realcall-audio/" \; 2>/dev/null
    cp -R "$M/logs" "$OUT/realcall-audio/" 2>/dev/null
    for f in "$OUT"/realcall-audio/*; do
      case "$f" in *.wav|*.flac|*.ogg|*.m4a|*.caf) log "audio $(basename "$f"): $(sox "$f" -n stat 2>&1 | grep -E 'Length|RMS +amplitude|Maximum amplitude' | tr -s ' ' | tr '\n' ';')";; esac
    done
  fi
  # each side as long as the call: a stretched recording (8 times too long once) is wrong audio
  stretched=0
  for f in "$OUT"/realcall-audio/mic.wav "$OUT"/realcall-audio/system.wav; do
    [ -f "$f" ] || continue
    len=$(sox "$f" -n stat 2>&1 | awk '/Length \(seconds\)/{printf "%d", $3}')
    log "$(basename "$f"): ${len:-?} s of audio for a ${call_s} s call"
    if [ -n "$len" ] && { [ "$len" -gt $((call_s * 3 / 2 + 10)) ] || [ "$len" -lt $((call_s / 2)) ]; }; then
      log "FAILED: $(basename "$f") is ${len} s long for a ${call_s} s call"; stretched=1
    fi
  done
  [ -n "$T" ] && [ -s "$T" ] || { log 'FAILED: no transcript from the real-audio call'; shot fail-realcall; exit 1; }
  [ "$stretched" = 0 ] || { shot fail-realcall-length; exit 1; }
  cp "$T" "$OUT/transcript-realcall.md"
  sides=0
  grep -q '\*\* Call:\*\*\|\] Call:' "$T" || { log 'FAILED: nothing from the other side (system audio) in the transcript'; sides=1; }
  grep -q '\] You:' "$T" || { log 'FAILED: nothing from your side (microphone) in the transcript'; sides=1; }
  sleep 4; shot 73-real-call-done
  [ "$sides" = 0 ] || exit 1
  log 'REAL AUDIO CALL FINISHED'
  ;;
detect)
  # Meeting detection: switched on in Settings like a person would, then a Zoom call starts (a stand-in
  # zoom.us app with a Zoom Meeting window and the microphone open) and Scribe should offer to record.
  settings || exit 1
  press Recording 20 recording || exit 1
  sleep 2
  if ! "$DESK" has 'On for*' 3 > /dev/null; then press 'Detect meeting calls' 20 detect-switch || exit 1; fi
  waitfor 'On for*' 20 detect-on || exit 1
  sleep 2; shot 80-detect-on
  osascript -e 'tell application "System Events" to keystroke "h" using command down' 2>/dev/null
  open -a /Applications/zoom.us.app
  sysallow zoom-microphone 15
  sleep 3; shot 81-zoom-call-started
  if ! waitfor 'Record this call?|Zoom call*|Record' 90 detect-offer; then
    "$DESK" systree > "$OUT/tree/detect-missing.system.txt" 2>&1; exit 1
  fi
  shot 82-detect-offer
  optional 'Not now' 10
  osascript -e 'tell application "zoom.us" to quit' 2>/dev/null; pkill -f zoom.us.app/Contents/MacOS/zoom.us
  sleep 8; shot 83-zoom-call-ended
  log 'DETECTION PASSED'
  ;;
relaunch)
  quit_app || exit 1
  log 'quit'
  sleep 3
  # the same test cloud, and the recorded call unless NO_REPLAY is set
  if [ -n "${NO_REPLAY:-}" ]; then
    bash "$TOOLS/launch.sh"
  else
    bash "$TOOLS/launch.sh" replay
  fi
  sleep 8
  space
  waitfor 'Settings' 120 space-after-relaunch || exit 1
  sleep 4; shot 50-after-relaunch
  log 'RELAUNCH PASSED'
  ;;
esac
