#!/bin/bash
# macOS's screen recorder hangs when the permission service restarts, and the piece it was filming is never
# written (the first dictation was missing from the film). So: "on" before touching permissions waits until
# record.sh has closed its piece, "off" lets it film again. Usage: film_hold.sh on|off
V="$RUNNER_TEMP/video"
[ "$(cat "$V/method" 2>/dev/null)" = screencapture ] && [ ! -f "$V/finished" ] || exit 0
if [ "$1" = off ]; then rm -f "$V/hold"; sleep 3; exit 0; fi
rm -f "$V/held"; touch "$V/hold"
for _ in $(seq 1 65); do [ -f "$V/held" ] && exit 0; sleep 1; done
echo 'the recorder did not pause: going on'
exit 0
