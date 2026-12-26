#!/bin/bash
# tap_probe.sh <scribe-audio-tap.swift>: two taps on the same speech, idle then with every core busy
set -u
P="$RUNNER_TEMP/probe"; mkdir -p "$P"; HERE="$(cd "$(dirname "$0")" && pwd)"
cp "$1" "$P/a.swift"; cp "$2" "$P/p.swift"
flags() { :; }
ALL='a b c d e f n'   # six of the old one, which is when it failed most, and the new one
swiftc -O -target arm64-apple-macos14.2 "$P/a.swift" -o "$P/a.bin" || exit 1
swiftc -O -target arm64-apple-macos14.2 "$P/p.swift" -o "$P/p.bin" || exit 1
for v in $ALL; do
  A="$P/Tap$v.app"; mkdir -p "$A/Contents/MacOS"
  cp "$P/$([ $v = n ] && echo p || echo a).bin" "$A/Contents/MacOS/tap"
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
sox "$P/one.wav" "$P/three.wav" repeat 2; sox "$P/three.wav" "$P/pad.wav" pad 0 12; sox "$P/pad.wav" "$P/three.wav" "$P/ref.wav"   # 12 s of true silence in the middle
for v in $ALL; do
  rm -f "$P/$v.in"; mkfifo "$P/$v.in"; (sleep 90 > "$P/$v.in") &
  open -n -a "$P/Tap$v.app" --stdin "$P/$v.in" --stdout "$P/$v.raw" --stderr "$P/$v.err.txt" --args $(flags $v)
done
sleep 4; date; afplay "$P/ref.wav"; date; sleep 1; pkill -f 'Tap[a-n].app'; sleep 1
"$RUNNER_TEMP/venv/bin/python" "$HERE/tap_probe.py" "$P" | tee "$P/result.txt"; for v in $ALL; do [ $v = d ] || head -2 "$P/$v.err.txt"; done
log show --last 2m --style compact --predicate 'process == "coreaudiod" AND eventMessage CONTAINS "Overload"' 2>/dev/null | cut -c12-19 | sort | uniq -c | tail -80 > "$P/overload.txt"; echo "overload seconds: $(wc -l < "$P/overload.txt")"
