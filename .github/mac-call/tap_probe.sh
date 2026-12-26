#!/bin/bash
# tap_probe.sh <scribe-audio-tap.swift>: two taps on the same speech, idle then with every core busy
set -u
P="$RUNNER_TEMP/probe"; mkdir -p "$P"; HERE="$(cd "$(dirname "$0")" && pwd)"
cp "$1" "$P/a.swift"
# b: only the tap in the aggregate, no output device to follow
grep -v -e 'kAudioAggregateDeviceMainSubDeviceKey' -e 'kAudioAggregateDeviceSubDeviceListKey' "$P/a.swift" > "$P/b.swift"
for v in a b; do
  A="$P/Tap$v.app"; mkdir -p "$A/Contents/MacOS"
  swiftc -O -target arm64-apple-macos14.2 "$P/$v.swift" -o "$A/Contents/MacOS/tap" || exit 1
  cat > "$A/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>tap</string><key>CFBundleIdentifier</key><string>test.tapprobe.$v</string>
<key>CFBundleName</key><string>Tap$v</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>Test</string></dict></plist>
PL
  codesign -s - --force "$A"
  DR="$(codesign -d -r- "$A" 2>&1 | sed -n 's/^.*designated => //p')"
  printf '%s' "$DR" | csreq -r- -b "$P/$v.csreq"; HEX="$(xxd -p "$P/$v.csreq" | tr -d '\n')"
  sqlite3 "$HOME/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, flags) VALUES ('kTCCServiceAudioCapture', 'test.tapprobe.$v', 0, 2, 3, 1, X'$HEX', 0);"
done
killall tccd 2>/dev/null; sudo killall tccd 2>/dev/null; sleep 2
say -v Samantha -o "$P/l1.wav" --file-format=WAVE --data-format=LEI16@48000 'Hi, thanks for joining. Can we review the launch plan for the Mac app today?'
say -v Samantha -o "$P/l2.wav" --file-format=WAVE --data-format=LEI16@48000 'Please send the test build to Sara by Monday and I will review the notes on Tuesday.'
sox "$P/l1.wav" "$P/g1.wav" pad 0 0.8; sox "$P/l2.wav" "$P/g2.wav" pad 0 4
sox "$P/g1.wav" "$P/g2.wav" "$P/g1.wav" "$P/g2.wav" "$P/ref.wav"
sox "$P/ref.wav" -n stat 2>&1 | grep Length
for load in idle busy; do
  for v in a b; do
    rm -f "$P/$v.in"; mkfifo "$P/$v.in"; (sleep 75 > "$P/$v.in") &
    open -n -a "$P/Tap$v.app" --stdin "$P/$v.in" --stdout "$P/$v-$load.raw" --stderr "$P/$v-$load.err.txt"
  done
  sleep 4
  if [ "$load" = busy ]; then for i in 1 2 3 4 5 6; do yes > /dev/null & done; fi
  sleep 2
  AUDIODEV='BlackHole 16ch' play -q "$P/ref.wav" 2> "$P/play-$load.txt"
  sleep 2; killall yes 2>/dev/null; pkill -f 'Tap[ab].app'; sleep 2
done
"$RUNNER_TEMP/venv/bin/python" "$HERE/tap_probe.py" "$P" | tee "$P/result.txt"; cat "$P"/*.err.txt "$P"/play-*.txt
