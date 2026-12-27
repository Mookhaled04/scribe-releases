#!/bin/bash
# tap_probe.sh <scribe-audio-tap.swift>: two taps on the same speech, idle then with every core busy
set -u
P="$RUNNER_TEMP/probe"; mkdir -p "$P"; HERE="$(cd "$(dirname "$0")" && pwd)"
# the same new helper three times, only the piece size differs: the device's own, 1024, 2048
sed '/kAudioDevicePropertyBufferFrameSize/d; /AudioObjectSetPropertyData(aggregateID/d; /var frames = pieceFrames/d' "$3" > "$P/a.swift"
sed 's/^let pieceFrames: UInt32 = 4096/let pieceFrames: UInt32 = 1024/' "$3" > "$P/p.swift"
sed 's/^let pieceFrames: UInt32 = 4096/let pieceFrames: UInt32 = 2048/' "$3" > "$P/q.swift"
grep -c 'BufferFrameSize' "$P/a.swift"; grep -h '^let pieceFrames' "$P/p.swift" "$P/q.swift"; swiftc -O -target arm64-apple-macos14.2 "$P/q.swift" -o "$P/q.bin" || exit 1
flags() { :; }
ALL='a b c d m n'   # a b: the released one, c d: the last fix, m n: the new one
swiftc -O -target arm64-apple-macos14.2 "$P/a.swift" -o "$P/a.bin" || exit 1
swiftc -O -target arm64-apple-macos14.2 "$P/p.swift" -o "$P/p.bin" || exit 1
for v in $ALL; do
  A="$P/Tap$v.app"; mkdir -p "$A/Contents/MacOS"
  case $v in a|b) from=a;; c|d) from=p;; *) from=q;; esac; cp "$P/$from.bin" "$A/Contents/MacOS/tap"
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
# a call: she talks, then listens for a while; the player runs all through it, as a call app does
k=0; files=""
for gap in 6 3.5 9 5 7 4 8 3; do
  k=$((k + 1)); sox "$P/l$((k % 2 + 1)).wav" "$P/t$k.wav" pad 0 $gap; files="$files $P/t$k.wav"
done
sox $files "$P/ref.wav"; soxi -D "$P/ref.wav"
for v in $ALL; do
  rm -f "$P/$v.in"; mkfifo "$P/$v.in"; (sleep 110 > "$P/$v.in") &
  open -n -a "$P/Tap$v.app" --stdin "$P/$v.in" --stdout "$P/$v.raw" --stderr "$P/$v.err.txt" --args $(flags $v)
done
# from 15 s to 55 s more work than the Mac has cores for, as when the speech model loads and writes
( sleep 19; for i in $(seq 1 $(( $(sysctl -n hw.ncpu) * 4 ))); do perl -e 'alarm 40; 1 while 1' & done; wait ) &
sleep 4; date; afplay "$P/ref.wav"; date; ps -axo time,command | grep 'Tap[a-n].app' | grep -v grep | awk '{print "cpu", $1, $2}' | sed 's|/Users.*Tap|Tap|' > "$P/cpu.txt"; sleep 1; pkill -f 'Tap[a-n].app'; sleep 1
"$RUNNER_TEMP/venv/bin/python" "$HERE/tap_probe.py" "$P" | tee "$P/result.txt"; cat "$P/cpu.txt"; for v in $ALL; do [ $v = d ] || head -2 "$P/$v.err.txt"; done
log show --last 2m --style compact --predicate 'process == "coreaudiod" AND eventMessage CONTAINS "Overload"' 2>/dev/null | cut -c12-19 | sort | uniq -c | tail -80 > "$P/overload.txt"; echo "overload seconds: $(wc -l < "$P/overload.txt")"
