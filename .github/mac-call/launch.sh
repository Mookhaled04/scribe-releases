#!/bin/bash
# Opens Scribe the way the Dock or Finder does (Launch Services), not as a child of the runner's
# shell: macOS then treats Scribe as the app asking for the microphone and system audio. Started
# from the shell, the prompt named the runner's agent ("hosted-compute-agent") instead.
# Usage: launch.sh [replay]   (env: APP OUT CLOUD_URL CALL_DIR)
set -u
n=$(ls "$OUT"/app.stdout*.txt 2>/dev/null | wc -l | tr -d ' ')
env=(--env "SCRIBE_CLOUD_URL=$CLOUD_URL")
[ "${1:-}" = replay ] && env+=(--env "SCRIBE_REPLAY_DIR=$CALL_DIR")
# a camera notch drawn on a Mac that has none, to test the island around it
[ -n "${FAKE_NOTCH:-}" ] && env+=(--env "SCRIBE_FAKE_NOTCH=$FAKE_NOTCH")
open -n -a "$APP" "${env[@]}" --stdout "$OUT/app.stdout.$n.txt" --stderr "$OUT/app.stdout.$n.txt" \
  --args --force-renderer-accessibility
echo "opened $APP through Launch Services${1:+ ($1)}"
