#!/bin/bash
# tap_probe.sh <scribe-audio-tap.swift>: two taps on the same speech, idle then with every core busy
set -u
P="$RUNNER_TEMP/probe"; mkdir -p "$P"; HERE="$(cd "$(dirname "$0")" && pwd)"
cp "$1" "$P/a.swift"
# c: the tap on the speaker device's own stream instead of a mix of every app
sed 's/CATapDescription(stereoGlobalTapButExcludeProcesses: \[\])/CATapDescription(excludingProcesses: [], deviceUID: defaultOutputUID(), stream: 0)/' "$P/a.swift" > "$P/c.swift"
# e: the shipped tap, read in bigger pieces
python3 - "$P" <<'PY'
import sys
P=sys.argv[1]; s=open(P+'/a.swift').read(); m='// 3. Stream:'
assert m in s
open(P+'/e.swift','w').write(s.replace(m,"""var frames = UInt32(4096)
var bufferAddress = address(kAudioDevicePropertyBufferFrameSize)
AudioObjectSetPropertyData(aggregateID, &bufferAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)
"""+m,1))
PY
for v in a c e; do
  A="$P/Tap$v.app"; mkdir -p "$A/Contents/MacOS"
  swiftc -O -target arm64-apple-macos14.2 "$P/$v.swift" -o "$A/Contents/MacOS/tap" || continue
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
sox "$P/g1.wav" "$P/l2.wav" "$P/one.wav" pad 0 0.8
sox "$P/one.wav" "$P/ref.wav" repeat 5
for v in a c e; do   # all three at the same moment, on the same sound
  rm -f "$P/$v.in"; mkfifo "$P/$v.in"; (sleep 90 > "$P/$v.in") &
  open -n -a "$P/Tap$v.app" --stdin "$P/$v.in" --stdout "$P/$v.raw" --stderr "$P/$v.err.txt"
done
sleep 4; date; afplay "$P/ref.wav"; date; sleep 1; pkill -f 'Tap[ace].app'; sleep 1
"$RUNNER_TEMP/venv/bin/python" "$HERE/tap_probe.py" "$P" | tee "$P/result.txt"; cat "$P"/*.err.txt | sort | uniq -c | head
log show --last 2m --style compact --predicate 'process == "coreaudiod" AND eventMessage CONTAINS "Overload"' 2>/dev/null | cut -c12-19 | sort | uniq -c | tail -80 > "$P/overload.txt"; echo "overload seconds: $(wc -l < "$P/overload.txt")"
