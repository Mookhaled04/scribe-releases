#!/bin/bash
# The Mac UI tests, run on the installed app through its real windows:
#   onboarding  sign in, then the first run: name to voice, what a Mac asks, your first call, writing by talking
#   call        New meeting, Record on the island, with a recorded two-person call in the side panel,
#               then the transcript
#   settings    every Settings page, Recording > Detect meeting calls (the meeting apps' icons) included
#   model       Settings > Models: switch to the other model and wait for its download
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
# a runner's screen capture can stop answering: one screenshot then waited 107 minutes, until the job was cancelled.
# Twenty seconds, then go on without that picture and start macOS's capture service again
# TextEdit stopped answering on macOS 26 and one of these waited 20 minutes (two runs, 2026-12-27)
osascript() { perl -e 'alarm 20; exec @ARGV' /usr/bin/osascript "$@"; }
open() { perl -e 'alarm 30; exec @ARGV' /usr/bin/open "$@"; }
screencapture() {
  perl -e 'alarm 20; exec @ARGV' /usr/sbin/screencapture "$@" 2>/dev/null && return 0
  log "no screenshot (${*: -1}): macOS did not answer"; killall replayd 2>/dev/null; return 0
}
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
  log "FAILED: no '$1' within $2 s ($3): $out"; shot "fail-$3"; onscreen "$3"; return 1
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
# words over the film: what the hand and the voice do right now
say_on_film() { [ -x "${CAPTION:-}" ] && { "$CAPTION" "$1" "$2" > /dev/null 2>&1 & }; return 0; }
# TextEdit with one blank page in the middle, its words big enough to read in the film
textedit_page() { # textedit_page <file>
  defaults write com.apple.TextEdit NSFixedPitchFont Helvetica; defaults write com.apple.TextEdit NSFixedPitchFontSize -int 24
  open -a TextEdit "$1"; sleep 4
  osascript -e 'tell application "System Events" to tell process "TextEdit"' -e 'set position of window 1 to {182, 230}' -e 'set size of window 1 to {660, 300}' -e 'end tell' > /dev/null 2>&1
}
quit_app() {
  osascript -e 'tell application id "com.meetscribe.hud" to quit' 2>/dev/null
  for i in $(seq 1 60); do ps -axo command | grep -F "$EXE" | grep -v -e grep -e '--type=' > /dev/null || return 0; sleep 1; done
  log 'FAILED: Scribe did not quit within 60 s'; shot fail-quit; return 1
}
# calls live in calls/ since storage v4, in meetings/ before it
transcripts() { ls "$DATA"/calls/*/outputs/transcript.md "$DATA"/meetings/*/outputs/transcript.md 2>/dev/null | wc -l | tr -d ' '; }
newest_call() { # newest_call [a file: only calls made after it]
  local d
  while IFS= read -r d; do
    [ -f "$d/manifest.json" ] || continue
    [ -z "${1:-}" ] || [ "$d" -nt "$1" ] || continue
    echo "${d%/}"; return 0
  done < <(ls -td "$DATA"/calls/*/ "$DATA"/meetings/*/ 2>/dev/null)
}
# A call as a person starts it: New meeting in Scribe, then Record on the island. The call opens in
# the side panel by itself. Builds where the side panel was off open the overlay's Start meeting.
start_call() { # start_call <step name>
  space
  "$DESK" has 'Search settings' 2 > /dev/null 2>&1 && "$DESK" press Close 5 > /dev/null 2>&1 && { log 'closed Settings'; sleep 1; }
  "$DESK" press 'Show overlay*' 2 > /dev/null 2>&1 && { log 'the overlay was hidden: shown again'; sleep 3; }
  press 'New meeting*' 60 "$1-new" || return 1
  sleep 1; shot "$1-start-card"
  # since 0.5.0-daybreak.3 New meeting starts the call by itself, with Cancel for its first seconds
  "$DESK" has 'Cancel|End|End the call|End meeting|I understand, start' 8 > /dev/null 2>&1 && { log 'New meeting started the call'; return 0; }
  press 'Record|Start meeting' 30 "$1-record"
}
# "Put the call beside it" is in the side window's menu. This tool brings Scribe forward before each click, and
# macOS then puts the main window over the side one, whose menu offers "Open at the side" instead: take that first.
put_beside() { # put_beside <step name>
  local menu='Side panel options|More|More options|Call options'
  press "$menu" 10 "$1-menu" || return 1
  sleep 1
  if "$DESK" has 'Open at the side' 1 > /dev/null 2>&1; then
    press 'Open at the side' 5 "$1-open-side" || return 1
    sleep 3; press "$menu" 10 "$1-side-menu" || return 1
    sleep 1
  fi
  press 'Put the call beside it*' 10 "$1"
}
# End, and the question it asks (both looks of it). A message still on screen can lie over the button: closed first.
end_call() { # end_call <step name>
  "$DESK" press Dismiss 1 > /dev/null 2>&1 && { log 'closed a message'; sleep 1; }
  press 'End the call|End meeting' 20 "$1-1" || return 1
  sleep 1; press 'End call|End meeting' 5 "$1-2"
}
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
# the one-time notice slides in after Record or Start meeting: let it settle before pressing (a click 1 s in
# landed where the button had been), then make sure the call started, pressing again if needed
consent() { # consent <required 0|1>
  local i OK='I understand, record|I understand, start'
  for i in 1 2 3; do
    "$DESK" has "$OK" 4 > /dev/null 2>&1 || break
    sleep 1.5; "$DESK" press "$OK" 3 > /dev/null 2>&1 && log "pressed the recording notice (try $i)"
    sleep 2
  done
  if "$DESK" has "$OK" 2 > /dev/null 2>&1; then log "FAILED: the consent card is still open"; shot fail-consent; return 1; fi
  "$DESK" has 'End the call|End meeting|End' 20 > /dev/null 2>&1 && return 0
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
  # never longer than 15 s: with a prompt unanswered macOS holds every sound, and one player waited 5 minutes
  speak() {
    AUDIODEV="BlackHole 2ch" play -q "$V/$1.wav" pad 0.3 0.6 > "$OUT/play-$1.log" 2>&1 & local p=$! i
    for i in $(seq 1 30); do kill -0 $p 2>/dev/null || { wait $p; return; }; sleep 0.5; done
    kill -9 $p 2>/dev/null; log "the player was still going after 15 s ($1)"
  }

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
  sleep 3; sysallow onboarding-microphone 20       # a new Mac asks once whether Scribe may use the microphone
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
      # the switch needs the owner's password: write what it writes, and say so as Settings does
      bash "$TOOLS/../mac-update/grant_tcc.sh" "$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')" accessibility | tee -a "$OUT/ui-$phase.log"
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
  echo > "$OUT/note.txt"; textedit_page "$OUT/note.txt"
  press 'Write it by talking' 15 write-by-talking || exit 1
  sleep 3; shot 20-apps
  if "$DESK" has 'Pick one to try it in*|Scribe writes in any app*' 5 > /dev/null 2>&1 && press 'TextEdit' 10 pick-textedit; then
    sleep 6; screencapture -x "$OUT/shots/21-away.png"
    log "IN FRONT: $(osascript -e 'tell application "System Events" to get name of first process whose frontmost is true' 2>&1)"
    say_on_film 7 'Holding ⌥ Space and saying: “Hello Mona, here are the new prices.”'
    (sleep 1.2; speak write) & v=$!; (sleep 3.5; screencapture -x "$OUT/shots/21-talking.png") & s=$!
    "$DESK" hold 49 alt 6; wait $v $s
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
  before="$(transcripts)"
  start_call 20-call || exit 1
  # the first recording asks once; later ones start straight away
  consent 1 || exit 1
  sleep 10; shot 21-call-starting
  for t in 20 35 50; do sleep 15; shot "22-call-${t}s"; done
  # the recorded call ends by itself; wait for its transcript: the final one, or the call's own
  # transcript while the final one waits for Scribe Cloud (the test cloud has no model key)
  got=""
  for i in $(seq 1 120); do
    if [ "$(transcripts)" -gt "$before" ]; then got=final; break; fi
    M="$(newest_call)"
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
  for row in Appearance Recording Notifications Transcript Notes Privacy Storage Models 'Wake word' People Projects Calendar Connectors About; do
    name="$(echo "$row" | tr ' A-Z' '-a-z')"
    # a Pro page's row is read with its tag ("Connectors Pro")
    if press "$row|$row Pro" 20 "settings-$name"; then
      sleep 3; shot "31-settings-$name"
      # the page that opened is the one asked for: its title, right of the list
      page="$(awk -F'	' '$1 == "AXStaticText" || $1 == "AXHeading" {split($3, r, " "); if (r[1] > 270 && r[1] < 300 && r[2] < 130) {print $2; exit}}' "$OUT/tree/31-settings-$name.txt")"
      [ "$page" = "$row" ] || { log "FAILED: $row opened \"$page\""; failed=1; }
    else failed=1; fi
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
  # Settings > Models since 2026-12: a row for each model, with In use, Download or Use this beside it
  press 'Models' 20 models || exit 1
  waitfor 'In use|Next call' 30 speech-model || exit 1
  sleep 2; shot 40-speech-model
  # the model in use is the name on the same row as "In use"
  cur="$(awk -F'	' '{split($3, r, " ")} $2 == "In use" || $2 == "Next call" {on = r[2]} $1 == "AXStaticText" && ($2 == "Nano" || $2 == "Standard") {y[$2] = r[2]}
    END {for (n in y) {d = y[n] - on; if (d < 0) d = -d; if (best == "" || d < least) {best = n; least = d}} print best}' "$OUT/tree/40-speech-model.txt")"
  [ -n "$cur" ] || { log 'FAILED: no Nano or Standard on the Models page'; shot fail-model-picker; exit 1; }
  if [ "$cur" = Nano ]; then want=Standard; else want=Nano; fi
  log "speech model now $cur, switching to $want"
  echo "$want" > "$OUT/model-wanted.txt"
  # the model not on this Mac is the only one with a Download
  press 'Download' 20 pick-model || exit 1
  # a less accurate model asks first
  optional "Use $want" 10
  sleep 5; shot 42-model-downloading
  # a percent and Pause while it runs; then nothing left to download, and Use this on the other model
  ready=0
  for i in $(seq 1 120); do
    "$DESK" tree "$OUT/tree/model-poll.txt" 2>/dev/null
    row="$(awk -F'	' '$2 ~ /^[0-9]+%( |$)/ || $2 == "Starting" || $2 == "In use" || $2 == "Next call" {printf "%s; ", $2}' "$OUT/tree/model-poll.txt")"
    [ $((i % 8)) = 1 ] && log "models: $row"
    if grep -q "	Use this	" "$OUT/tree/model-poll.txt" && ! grep -q -E '^AXButton	(Download|Pause|Resume)	' "$OUT/tree/model-poll.txt"; then ready=1; break; fi
    if "$DESK" has 'Speech model download stopped*' 1 > /dev/null 2>&1; then log "FAILED: the $want download stopped"; shot fail-model-stopped; exit 1; fi
    sleep 15
  done
  [ "$ready" = 1 ] || { log "FAILED: $want not ready within 30 minutes ($row)"; shot fail-model-download; exit 1; }
  shot 43-model-done
  log 'BOTH SPEECH MODELS DOWNLOADED'
  log "MODEL SWITCHED TO $want"
  ;;
share)
  # Is the overlay kept out of a screen share? Three captures, each by ScreenCaptureKit (what Zoom,
  # Teams and Meet in Chrome use) and by screencapture: Hide off, Hide on (Cmd+Shift+S), overlay gone
  # (Cmd+Shift+H). share_check.py compares the overlay's windows across them.
  S="$OUT/share"; mkdir -p "$S"
  "$DESK" has 'Scribe, collapsed' 4 > /dev/null 2>&1 || overlay   # the folded island counts: it is what a call shows
  sleep 2; shot 60-share-overlay
  cap() { perl -e 'alarm 30; exec @ARGV' "$SHOT" "$S/$1-sck.png" > "$S/$1-sck.txt" 2>&1; screencapture -x "$S/$1-sc.png"; "$DESK" sharing Scribe > "$S/$1-windows.txt"; log "captured $1: $(cat "$S/$1-sck.txt")"; }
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
  sleep 12; shot 65-before-real-start
  start_call 65-real || exit 1
  consent 0
  sysallow call-microphone 20
  sysallow call-screen-and-audio 20
  sleep 8; shot 66-real-call-first-seconds
  "$DESK" tree "$OUT/tree/66-real-call.txt"
  end_call end
  sleep 10; shot 67-after-first-real-call
  log 'PERMISSIONS RECORDED'
  ;;
realcall)
  # The test call played into the virtual microphone (BlackHole 2ch: your side) and the speakers
  # (BlackHole 16ch: the other side), recorded the real way, as a person starts and ends a call.
  touch "$OUT/realcall.start"
  shot 70-real-call-before
  start_call 70-realcall || exit 1
  consent 1 || exit 1
  sysallow realcall 8
  sleep 6
  AUDIODEV="BlackHole 2ch" play -q "$CALL_DIR/mic.wav" > "$OUT/play-mic.log" 2>&1 &
  p1=$!
  # the other side through macOS's own player, as an app's sound is. This step is the regression test for the tap
  # that went silent on macOS 26 while the Mac still played (scripts/macos/scribe-audio-tap.swift in the source repo)
  afplay "$CALL_DIR/system.wav" > "$OUT/play-system.log" 2>&1 &
  p2=$!
  sleep 15; shot 71-real-call-playing
  wait $p1 $p2
  sleep 6; shot 72-real-call-played
  end_call realcall-end
  call_s=$(( $(date +%s) - $(stat -f %m "$OUT/realcall.start") ))
  # the call's own folder (Scribe may add it to an open meeting as a part): the newest made since start
  # The transcript a person sees: the final one, or the call's own transcript while the final one
  # waits for Scribe Cloud (the test cloud has no model key, so a Cloud call's final pass waits)
  M=""; T=""
  for i in $(seq 1 120); do
    M="$(newest_call "$OUT/realcall.start")"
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
  if ! "$DESK" has 'Detect meeting calls On for*|On for*' 3 > /dev/null; then press 'Detect meeting calls' 20 detect-switch || exit 1; fi
  waitfor 'Detect meeting calls On for*|On for*' 20 detect-on || exit 1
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
pen)
  # The pen: Option+P and talk, hold Shift to draw on the screen, Option+P again to finish
  quit_app || exit 1
  DR="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
  # screenshots of what you circle need Screen Recording, as System Settings gives it; typing was allowed in the first run
  bash "$TOOLS/../mac-update/grant_tcc.sh" "$DR" | tee "$OUT/tcc.txt"
  bash "$TOOLS/launch.sh"; sleep 15; space
  say -o "$OUT/one.wav" --file-format=WAVE --data-format=LEI16@48000 'Look at this price here. It is too high for Mona. Please change it before Friday.'
  say -o "$OUT/two.wav" --file-format=WAVE --data-format=LEI16@48000 'The first plan is good, so keep it as it is. The third price is too high for Mona. Please change it before Friday.'
  T="$OUT/pen.txt"; : > "$T"; bad=0; n=0; TAKES="$HOME/Library/Application Support/Meet Scribe/annotations"
  typed() { DESK_ONLY=com.apple.TextEdit "$DESK" systree | awk -F'\t' '$1 == "AXTextArea" {print $2}'; }
  whole() { osascript -e 'tell application "TextEdit" to get text of document 1' 2>/dev/null; }
  folders() { ls "$TAKES" 2>/dev/null | grep -c scribe-annotate-; }
  page() { # three prices to draw on, the cursor on the empty line under them
    osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null; pkill -x TextEdit; sleep 1
    n=$((n + 1)); printf '{\\rtf1\\ansi{\\fonttbl\\f0 Helvetica;}\\f0\\fs48 Plan A: 10 dollars\\par Plan B: 20 dollars\\par Plan C: 40 dollars\\par \\par }' > "$OUT/prices-$n.rtf"
    textedit_page "$OUT/prices-$n.rtf"; "$DESK" key 125 cmd; sleep 1
    was="$(folders)"
  }
  verdict() { # verdict <what> <pictures expected>
    local i got='' new='' pics=0 ok=no want="$2"
    for i in $(seq 1 60); do [ "$want" = 0 ] && { sleep 14; break; }; [ "$(folders)" -gt "$was" ] && whole | grep -qi 'friday' && break; sleep 1; done
    sleep 4; got="$(whole | tr '\n' ' ')"
    if [ "$(folders)" -gt "$was" ]; then
      new="$TAKES/$(ls -t "$TAKES" | grep -m1 scribe-annotate-)"; pics="$(ls "$new/frames" 2>/dev/null | grep -c jpg)"
      mkdir -p "$OUT/pen-$n"; cp -R "$new/." "$OUT/pen-$n/" 2>/dev/null
    fi
    if [ "$want" = 0 ]; then [ "$(folders)" = "$was" ] && ! echo "$got" | grep -qi friday && ok=yes
    else [ "$pics" = "$want" ] && echo "$got" | grep -qi mona && echo "$got" | grep -qi friday && ok=yes; fi
    shot "p-$n-result"; [ "$ok" = yes ] && ok=PASS || { ok=FAIL; bad=1; }
    printf '%s | %s | pictures: %s of %s | page: %s\n' "$ok" "$1" "$pics" "$want" "$(echo "$got" | cut -c1-600)" >> "$T"; log "$ok: $1, $pics of $want pictures"
  }
  voice() { AUDIODEV="BlackHole 2ch" play -q "$OUT/$1.wav" > /dev/null 2>&1; }
  page; say_on_film 10 'Pen: ⌥P, talking, holding Shift to circle the price, then ⌥P'
  "$DESK" taps 35 alt 1; sleep 1.5; screencapture -x "$OUT/shots/p-1-pen-out.png"
  voice one & v=$!; sleep 1; "$DESK" loop 178 312 262 44; screencapture -x "$OUT/shots/p-1-drawn.png"; wait $v; sleep 1
  "$DESK" taps 35 alt 1; verdict 'one circle while talking' 1
  page; say_on_film 12 'Pen: two circles in one go'
  "$DESK" taps 35 alt 1; sleep 1.5
  voice two & v=$!; sleep 0.6; "$DESK" loop 178 254 262 44; sleep 1; "$DESK" loop 178 312 262 44; screencapture -x "$OUT/shots/p-2-drawn.png"; wait $v; sleep 1
  "$DESK" taps 35 alt 1; verdict 'two circles in one go' 2
  page; say_on_film 8 'Pen: a circle, then Esc throws it away'
  "$DESK" taps 35 alt 1; sleep 1.5
  voice one & v=$!; sleep 1; "$DESK" loop 178 312 262 44; sleep 0.5; "$DESK" key 53; wait $v; verdict 'a circle, then Esc' 0
  osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null
  cat "$T" | tee -a "$GITHUB_STEP_SUMMARY"
  [ "$bad" = 0 ] || { log 'PEN FAILED'; exit 1; }
  log 'PEN PASSED'
  ;;
modes)
  # The four ways the dictation key can work, each picked in Settings, each pressed right and pressed wrong
  A='Hi Mona, the new prices are ready.'; B='I will send them to you on Friday morning.'
  say -o "$OUT/first.wav" --file-format=WAVE --data-format=LEI16@48000 "$A"
  say -o "$OUT/both.wav" --file-format=WAVE --data-format=LEI16@48000 "$A $B"
  say -o "$OUT/second.wav" --file-format=WAVE --data-format=LEI16@48000 "$B"
  T="$OUT/modes.txt"; : > "$T"; bad=0; n=0
  voice() { AUDIODEV="BlackHole 2ch" play -q "$OUT/$1.wav" > /dev/null 2>&1; }
  typed() { DESK_ONLY=com.apple.TextEdit "$DESK" systree | awk -F'\t' '$1 == "AXTextArea" {print $2}'; }
  saved() { "$PY" - "$HOME/Library/Application Support/Meet Scribe/settings.json" <<'PYEOF'
import json, sys
print((json.load(open(sys.argv[1], encoding='utf8')).get('dictation') or {}).get('mode', 'hold (the usual one, never changed)'))
PYEOF
  }
  page() { # a blank page in front, ready to type in
    osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null; pkill -x TextEdit; sleep 1
    n=$((n + 1)); printf '' > "$OUT/page-$n.txt"; textedit_page "$OUT/page-$n.txt"
  }
  choose() { # choose <mode id> <name> <the start of what Settings says about it>
    osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null
    settings || return 1
    press 'AXButton:Dictation' 20 "$1-page" || return 1
    sleep 1; press 'How the key works*' 15 "$1-list" || return 1
    sleep 1; shot "m-$1-list"
    press "$3*|$2 $3*" 10 "$1-pick" || return 1
    sleep 2; shot "m-$1-picked"; log "MODE $2: saved as \"$(saved)\""
    [ "$(saved | cut -d' ' -f1)" = "$1" ] || { log "FAILED: $2 was not saved"; bad=1; return 1; }
  }
  # judge <mode> <what was pressed> <all|first|none>: what should be on the page
  judge() {
    local got='' i ok=no low
    if [ "$3" = none ]; then sleep 14; got="$(typed)"
    else for i in $(seq 1 70); do got="$(typed)"; [ -n "$got" ] && break; sleep 1; done; sleep 2; got="$(typed)"; fi
    low="$(echo "$got" | tr 'A-Z' 'a-z')"
    case "$3" in
      none) [ -z "$(echo "$got" | tr -d '[:space:]')" ] && ok=yes ;;
      first) echo "$low" | grep -q prices && ! echo "$low" | grep -q friday && ok=yes ;;
      all) echo "$low" | grep -q prices && [ "$(echo "$low" | grep -o friday | wc -l | tr -d ' ')" = 1 ] && ok=yes ;;
    esac
    shot "m-$n-result"
    [ "$ok" = yes ] && ok=PASS || { ok=FAIL; bad=1; }
    printf '%s | %s | %s | should type: %s | typed "%s"\n' "$ok" "$1" "$2" "$3" "$got" >> "$T"; log "$ok: $1, $2 (should type: $3): \"$got\""
  }
  mid() { (sleep 3; screencapture -x "$OUT/shots/m-$n-talking.png") & }
  hold() { # hold <mode> <all|none>: 8 s with the key down
    page; say_on_film 8 "$1: holding the key and talking"; mid; (sleep 1; voice both) & local v=$!
    "$DESK" hold 49 alt 8; wait $v; judge "$1" 'hold and talk' "$2"
  }
  quiet() { # quiet <mode> <taps> <all|none>: hands free, then silence ends it
    page; say_on_film 8 "$1: $2 tap(s), then talking with no key held"; mid
    "$DESK" taps 49 alt "$2"; sleep 0.7; voice both; judge "$1" "$2 tap(s), talk, go quiet" "$3"
  }
  stop() { # stop <mode> <taps>: a tap ends it early, so what is said after the tap is not typed
    page; say_on_film 8 "$1: $2 tap(s), talking, then one tap to stop early"; mid
    "$DESK" taps 49 alt "$2"; sleep 0.7; voice first; sleep 0.1; "$DESK" taps 49 alt 1; sleep 0.3; voice second
    judge "$1" "$2 tap(s), talk, tap to stop" first
  }
  if choose hold 'Hold or double-tap' 'Hold to talk and let go to type, or'; then
    hold 'Hold or double-tap' all; quiet 'Hold or double-tap' 2 all; stop 'Hold or double-tap' 2; quiet 'Hold or double-tap' 1 none
  fi
  if choose hold_only 'Hold' 'Hold to talk. It types'; then hold Hold all; quiet Hold 2 none; fi
  if choose tap 'Tap' 'One tap to talk'; then quiet Tap 1 all; stop Tap 1; fi
  if choose double 'Double-tap' 'Two taps to talk'; then quiet Double-tap 2 all; hold Double-tap none; quiet Double-tap 1 none; fi
  osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null
  log "$(wc -l < "$T" | tr -d ' ') of 11 presses tried"; cat "$T" | tee -a "$GITHUB_STEP_SUMMARY"
  [ "$bad" = 0 ] && [ "$(wc -l < "$T" | tr -d ' ')" = 11 ] || { log 'MODES FAILED'; exit 1; }
  log 'MODES PASSED'
  ;;
dictate)
  # Hold the key, talk, let go: the words go into another app. First without the permission to type (the
  # words must wait on the clipboard), then with it. Then a call's window is put beside Scribe.
  WORDS='Hi Mona, the new prices are ready. I will send them to you on Friday morning.'
  say -o "$OUT/dictate.wav" --file-format=WAVE --data-format=LEI16@48000 "$WORDS"
  pad() { "$DESK" syspress 'Deny|Not Now' 3 > /dev/null 2>&1; }
  textedit() { # a blank document in front, ready to type in
    osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null; pkill -x TextEdit; sleep 1
    printf '' > "$OUT/typed-$1.txt"; textedit_page "$OUT/typed-$1.txt"
  }
  typed() { DESK_ONLY=com.apple.TextEdit "$DESK" systree | awk -F'\t' '$1 == "AXTextArea" {print $2}'; }
  talk() { # talk <seconds> <screenshot>: hold Option+Space while the line plays into the microphone
    say_on_film "$1" "Holding ⌥ Space and saying: “${WORDS}”"
    (sleep 1; AUDIODEV="BlackHole 2ch" play -q "$OUT/dictate.wav" > "$OUT/play-dictate.log" 2>&1) & local v=$!
    (sleep 4; screencapture -x "$OUT/shots/$2.png") & local s=$!
    "$DESK" hold 49 alt "$1"; wait $v $s
  }
  heard() { echo "$1" | tr 'A-Z' 'a-z' | grep -qE 'mona|prices|friday|morning'; }
  # the first run already let Scribe type: take that back, as a person can, and open Scribe again
  quit_app || exit 1
  bash "$TOOLS/film_hold.sh" on
  sudo tccutil reset Accessibility com.meetscribe.hud 2>&1 | tee -a "$OUT/ui-$phase.log"
  sleep 2; bash "$TOOLS/film_hold.sh" off
  bash "$TOOLS/launch.sh"; sleep 12
  settings || exit 1
  press 'AXButton:Dictation' 20 dictation || exit 1
  # on already when the first run tried it: a click would switch it off
  sleep 2; is_on="$("$DESK" value 'AXCheckBox:Dictation' 20)"; log "the Dictation switch says: $is_on"
  [ "$is_on" = 1 ] || press 'AXCheckBox:Dictation' 20 dictation-on || exit 1
  sleep 4; sysallow dictation-accessibility 6; pad
  space; waitfor 'Allow Scribe to type' 20 typing-not-allowed || exit 1
  shot 90-dictation-not-allowed
  printf 'before' | pbcopy
  textedit blocked; talk 8 91-talking-without-permission; sleep 1; shot 91-dictated-without-permission
  # Scribe was opened a moment ago, so this take loads the speech model first: 17 to 19 s on these Macs with
  # nothing else going on. Scribe itself gives a take 90 s. macOS's question stays up for the first minute.
  asked=$(date +%s); clip=before
  for i in $(seq 1 100); do
    clip="$(pbpaste)"; [ "$clip" != before ] && break
    [ "$i" = 60 ] && { log 'no words after a minute: answering the question macOS has on screen'; pad; }
    sleep 1
  done
  log "the words took $(( $(date +%s) - asked )) s after the key came up"
  pad; sleep 2; shot 91-words-kept
  log "without the permission: clipboard \"$clip\", typed \"$(typed)\""
  heard "$clip" || { log 'FAILED: the words are not on the clipboard'; shot fail-dictate-clipboard; exit 1; }
  bash "$TOOLS/../mac-update/grant_tcc.sh" "$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')" accessibility | tee -a "$OUT/tcc.txt"
  space; gone=0
  for i in $(seq 1 10); do "$DESK" has 'Allow Scribe to type' 1 > /dev/null 2>&1 || { gone=1; break; }; sleep 2; done
  if [ "$gone" = 1 ]; then log 'the permission was noticed without a restart'
  else log 'the permission was not noticed by itself: Scribe is opened again'; quit_app || exit 1; sleep 2; bash "$TOOLS/launch.sh"; sleep 12; fi
  textedit allowed; talk 10 92-talking; say_on_film 5 'The key is up: Scribe types it where the cursor is'
  for i in $(seq 1 30); do words="$(typed)"; [ -n "$words" ] && break; sleep 1; done
  sleep 3; shot 92-dictated
  log "with the permission (10s hold): typed \"$words\""
  heard "$words" || { log 'FAILED: the words were not typed into TextEdit after 10s hold'; exit 1; }
  times="$(echo "$words" | tr 'A-Z' 'a-z' | grep -o friday | wc -l | tr -d ' ')"
  log "typed once after 10s hold: $times time(s)"
  [ "${times:-0}" -le 1 ] || { log "FAILED: 10s hold repeated the take ($times times)"; exit 1; }
  # Escape cancels while listening: nothing is typed or pasted into TextEdit
  printf 'cancel-before' | pbcopy
  textedit cancelled; say_on_film 7 'Holding ⌥ Space and talking, then Esc: nothing is written'
  (sleep 1; AUDIODEV="BlackHole 2ch" play -q "$OUT/dictate.wav" > "$OUT/play-dictate-cancel.log" 2>&1) &
  p_aud=$!
  ("$DESK" hold 49 alt 5) &
  p_hold=$!
  sleep 2.5
  "$DESK" key 53
  wait $p_hold $p_aud
  sleep 4
  cancel_words="$(typed)"; cancel_clip="$(pbpaste)"
  log "after Escape cancel: typed \"$cancel_words\", clipboard \"$cancel_clip\""
  [ -z "$cancel_words" ] || { log "FAILED: Escape did not cancel dictation (typed \"$cancel_words\")"; shot fail-dictate-escape; exit 1; }
  [ "$cancel_clip" = 'cancel-before' ] || { log "FAILED: Escape cancel overwrote clipboard (\"$cancel_clip\")"; shot fail-dictate-escape; exit 1; }
  osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null; pkill -x TextEdit
  log 'DICTATION PASSED'
  # the call's window beside Scribe: the stand-in Zoom, during a call (normal, minimized restore, full-screen refusal)
  start_call 93-beside || exit 1
  consent 0; sleep 6
  open -a /Applications/zoom.us.app; sleep 4
  sysallow beside-zoom-microphone 5   # asked here when step 10 was left out
  before="$("$DESK" windows zoom.us | head -1 | cut -f3)"
  put_beside beside || exit 1
  sleep 4; shot 94-call-beside
  after="$("$DESK" windows zoom.us | head -1 | cut -f3)"
  log "the call's window: $before -> $after"
  [ -n "$after" ] && [ "$before" != "$after" ] || { log 'FAILED: the call window did not move'; end_call beside-end; pkill -f zoom.us.app/Contents/MacOS/zoom.us; exit 1; }
  # minimized restore: minimize zoom.us to the Dock, then Put the call beside it must bring it back
  "$DESK" minimize zoom.us || { log 'FAILED: could not minimize zoom.us'; end_call beside-end; pkill -f zoom.us.app/Contents/MacOS/zoom.us; exit 1; }
  sleep 2
  min_before="$("$DESK" winstate zoom.us 2>&1)"
  log "zoom.us after minimize: $min_before"
  echo "$min_before" | grep -q 'minimized=1' || { log "FAILED: zoom.us did not minimize ($min_before)"; end_call beside-end; pkill -f zoom.us.app/Contents/MacOS/zoom.us; exit 1; }
  put_beside beside-min || exit 1
  sleep 4; shot 95-call-beside-restored
  min_after="$("$DESK" winstate zoom.us 2>&1)"
  log "zoom.us after restore beside: $min_after"
  echo "$min_after" | grep -q 'minimized=0' || { log "FAILED: minimized zoom.us was not restored ($min_after)"; end_call beside-end; pkill -f zoom.us.app/Contents/MacOS/zoom.us; exit 1; }
  # full-screen refusal: put zoom.us in native full screen, return to Scribe, verify Scribe refuses without leaving full screen
  "$DESK" fullscreen zoom.us on || log 'fullscreen toggle returned non-zero (checking state)'
  fs_on=0
  for i in $(seq 1 10); do
    "$DESK" winstate zoom.us 2>/dev/null | grep -q 'fullscreen=1' && { fs_on=1; break; }
    sleep 1
  done
  if [ "$fs_on" = 1 ]; then
    space; sleep 2
    put_beside beside-fs || exit 1
    sleep 2; shot 96-call-beside-fullscreen
    waitfor 'That window is full screen*' 10 beside-fullscreen || { "$DESK" fullscreen zoom.us off 2>/dev/null; end_call beside-end; pkill -f zoom.us.app/Contents/MacOS/zoom.us; exit 1; }
    fs_after="$("$DESK" winstate zoom.us 2>&1)"
    log "zoom.us after full-screen beside: $fs_after"
    echo "$fs_after" | grep -q 'fullscreen=1' || { log "FAILED: full-screen window was modified ($fs_after)"; "$DESK" fullscreen zoom.us off 2>/dev/null; end_call beside-end; pkill -f zoom.us.app/Contents/MacOS/zoom.us; exit 1; }
    "$DESK" fullscreen zoom.us off 2>/dev/null; sleep 2
  else
    log 'NOTE: zoom.us did not enter native full screen on this runner; skipping full-screen refusal assertion'
  fi
  end_call beside-end; pkill -f zoom.us.app/Contents/MacOS/zoom.us
  log 'CALL BESIDE PASSED'
  # helper files command: place a file URL on NSPasteboard and read it back
  HELPER="$APP/Contents/Resources/engine/bin/scribe-mac-helper"
  PEN_IMG="$OUT/pen-clip-test.png"
  cp "$OUT/shots/92-dictated.png" "$PEN_IMG"
  files_req="$(node -e 'console.log(JSON.stringify({id:1,cmd:"files",paths:[process.argv[1]]}))' "$PEN_IMG")"
  files_out="$((printf '%s\n' "$files_req"; sleep 1; printf '{"id":2,"cmd":"quit"}\n'; sleep 0.5) | "$HELPER" 2>&1)"
  log "helper files reply: $(echo "$files_out" | tr '\n' ' ')"
  echo "$files_out" | grep -q '"ok":true' || { log 'FAILED: scribe-mac-helper files command did not return ok:true'; exit 1; }
  pb_files="$("$DESK" pbfiles)"
  log "NSPasteboard file URLs: $pb_files"
  echo "$pb_files" | grep -Fq 'pen-clip-test.png' || { log "FAILED: pen file URL not found on NSPasteboard ($pb_files)"; exit 1; }
  log 'CLIPBOARD FILES PASSED'
  # pen send to Terminal: 0700 .command script in Scribe data dir launched via /usr/bin/open -a Terminal (with quote & spaces in folder)
  PEN_DIR="$OUT/pen-dir/it's a test"
  PEN_MARK="$OUT/pen-terminal-cwd.txt"
  PEN_SCRIPT="$DATA/pen-send-e2e.command"
  mkdir -p "$PEN_DIR"; rm -f "$PEN_MARK" "$PEN_SCRIPT"
  node - "$PEN_DIR" "$PEN_MARK" "$PEN_SCRIPT" <<'NODE'
const fs = require('node:fs');
const q = (s) => "'" + String(s).replace(/'/g, "'\\''") + "'";
const [dir, mark, script] = process.argv.slice(-3);
fs.writeFileSync(script, ['#!/bin/sh', `cd ${q(dir)} || exit 1`, `pwd > ${q(mark)}`, 'exit 0', ''].join('\n'), { mode: 0o700 });
NODE
  /usr/bin/open -a Terminal "$PEN_SCRIPT"
  got_cwd=""
  for i in $(seq 1 20); do [ -s "$PEN_MARK" ] && { got_cwd="$(cat "$PEN_MARK")"; break; }; sleep 1; done
  shot 97-pen-terminal
  osascript -e 'tell application "Terminal" to quit' 2>/dev/null; pkill -x Terminal 2>/dev/null || true
  rm -f "$PEN_SCRIPT"
  log "pen Terminal cwd: \"$got_cwd\" (expected \"$PEN_DIR\")"
  [ -n "$got_cwd" ] && [ "$(cd "$PEN_DIR" && pwd -P)" = "$(cd "$got_cwd" && pwd -P)" ] || { log 'FAILED: Terminal .command did not run in target folder'; exit 1; }
  log 'PEN TERMINAL PASSED'
  # Claude Code installer failover: bash -o pipefail must return non-zero when curl fails (never exit 0 from empty bash stdin)
  if bash -o pipefail -c 'curl -fsSL https://127.0.0.1:1/install.sh | bash' >/dev/null 2>&1; then
    log 'FAILED: pipefail installer check exited 0 on failed curl'; exit 1
  fi
  log 'INSTALLER PIPEFAIL PASSED'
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
