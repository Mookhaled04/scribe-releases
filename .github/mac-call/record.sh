#!/bin/bash
# Smooth screen video for the Mac UI tests: macOS's own recorder (screencapture -v, as Cmd+Shift+5,
# hardware encoder) in 45-second pieces, each closed by its own duration, until $1/stop exists.
# If the runner cannot record that way, ffmpeg's AVFoundation capture at 30 fps; the last resort is
# a screenshot every half second (choppy). Usage: record.sh <dir>
set -u
D="$1"; mkdir -p "$D"
probe="$D/probe.mov"
screencapture -v -V 2 -x "$probe" > "$D/probe.log" 2>&1
if [ -s "$probe" ]; then
  echo screencapture > "$D/method"; rm -f "$probe"
  # short pieces, each ended by its own duration: a recording stopped by a signal from a script
  # was never written (every piece of the first filmed run was lost)
  n=0
  while [ ! -f "$D/stop" ]; do
    # film_hold.sh: permissions are about to change, which hangs the recorder. Nothing is filmed until it says so
    if [ -f "$D/hold" ]; then
      touch "$D/held"
      for _ in $(seq 1 60); do [ -f "$D/hold" ] && [ ! -f "$D/stop" ] || break; sleep 1; done
      rm -f "$D/hold" "$D/held"
      continue
    fi
    # it can still hang, and that piece is lost: one that is 12 s late is stopped and the next one starts
    screencapture -v -V 45 -x "$D/part-$(printf '%03d' $n).mov" >> "$D/record.log" 2>&1 &
    p=$!
    for _ in $(seq 1 57); do kill -0 $p 2>/dev/null || break; sleep 1; done
    kill -9 $p 2>/dev/null && { echo "piece $n: hung, stopped" >> "$D/record.log"; killall replayd 2>/dev/null; }
    wait $p 2>/dev/null
    echo "piece $n: exit $?, $(stat -f %z "$D/part-$(printf '%03d' $n).mov" 2>/dev/null || echo missing) bytes" >> "$D/record.log"
    n=$((n + 1))
  done
  touch "$D/finished"
  exit 0
fi
command -v ffmpeg >/dev/null || brew install -q ffmpeg >/dev/null 2>&1
screen="$(ffmpeg -hide_banner -f avfoundation -list_devices true -i '' 2>&1 | grep -o '\[[0-9]*\] Capture screen 0' | grep -o '[0-9]*' | head -1)"
if [ -n "$screen" ]; then
  echo ffmpeg > "$D/method"
  mkfifo "$D/ffin"
  # q on stdin closes the file properly
  ( while [ ! -f "$D/stop" ]; do sleep 1; done; echo q ) > "$D/ffin" &
  ffmpeg -hide_banner -loglevel warning -f avfoundation -capture_cursor 1 -framerate 30 -i "$screen:none" \
    -c:v h264_videotoolbox -b:v 6M -pix_fmt yuv420p "$D/part-000.mov" < "$D/ffin" > "$D/record.log" 2>&1 \
    || ffmpeg -hide_banner -loglevel warning -f avfoundation -capture_cursor 1 -framerate 30 -i "$screen:none" \
      -c:v libx264 -preset ultrafast -crf 23 -pix_fmt yuv420p "$D/part-000.mov" < "$D/ffin" >> "$D/record.log" 2>&1
  exit 0
fi
echo screenshots > "$D/method"
n=0
while [ ! -f "$D/stop" ]; do
  screencapture -x -t jpg "$D/$(printf '%05d' $n).jpg" 2>/dev/null && n=$((n + 1)); sleep 0.5
done
