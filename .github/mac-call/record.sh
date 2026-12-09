#!/bin/bash
# Smooth screen video for the Mac UI tests: macOS's own recorder (screencapture -v, as Cmd+Shift+5,
# hardware encoder) in 10-minute pieces, each closed cleanly by its duration, until $1/stop exists.
# If the runner cannot record that way, ffmpeg's AVFoundation capture at 30 fps; the last resort is
# a screenshot every half second (choppy). Usage: record.sh <dir>
set -u
D="$1"; mkdir -p "$D"
probe="$D/probe.mov"
screencapture -v -V 2 -x "$probe" > "$D/probe.log" 2>&1
if [ -s "$probe" ]; then
  echo screencapture > "$D/method"; rm -f "$probe"
  n=0
  while [ ! -f "$D/stop" ]; do
    screencapture -v -V 600 -x "$D/part-$(printf '%03d' $n).mov" >> "$D/record.log" 2>&1 &
    pid=$!
    while kill -0 $pid 2>/dev/null; do
      # stop early: SIGINT ends a recording and still writes the file
      [ -f "$D/stop" ] && { kill -INT $pid; wait $pid; break; }
      sleep 1
    done
    n=$((n + 1))
  done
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
