#!/bin/bash
# Stops record.sh and makes one shareable video of what it recorded.
# Usage: record_finish.sh <record dir> <out.mp4>
set -u
V="$1"; OUTV="$2"
touch "$V/stop"
for i in $(seq 1 30); do pgrep -f 'screencapture -v|ffmpeg -hide_banner' > /dev/null || break; sleep 1; done
command -v ffmpeg > /dev/null || brew install -q ffmpeg > /dev/null 2>&1
if ls "$V"/part-*.mov > /dev/null 2>&1; then
  for f in "$V"/part-*.mov; do [ -s "$f" ] && echo "file '$f'"; done > "$V/list.txt"
  # the recorder's own frames, re-encoded once to a shareable size
  ffmpeg -loglevel error -y -f concat -safe 0 -i "$V/list.txt" -vf "scale='min(1920,iw)':-2,format=yuv420p" \
    -c:v h264_videotoolbox -b:v 5M -movflags +faststart "$OUTV" \
    || ffmpeg -loglevel error -y -f concat -safe 0 -i "$V/list.txt" -vf "scale='min(1920,iw)':-2,format=yuv420p" \
      -c:v libx264 -preset veryfast -crf 24 -movflags +faststart "$OUTV"
elif ls "$V"/*.jpg > /dev/null 2>&1; then
  ffmpeg -loglevel error -y -framerate 2 -i "$V/%05d.jpg" -vf "scale=1280:-2,format=yuv420p" -c:v libx264 -crf 24 "$OUTV"
fi
echo "recorded with: $(cat "$V/method" 2>/dev/null)"
ffprobe -v error -show_entries stream=width,height,avg_frame_rate -show_entries format=duration,size -of compact "$OUTV" 2>/dev/null \
  || echo "no video made"
cp "$V"/*.log "$(dirname "$OUTV")/" 2>/dev/null || true
exit 0
