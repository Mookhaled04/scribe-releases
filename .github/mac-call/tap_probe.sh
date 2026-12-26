#!/bin/bash
# tap_probe.sh <scribe-audio-tap.swift>: two taps on the same speech, idle then with every core busy
set -u
P="$RUNNER_TEMP/probe"; mkdir -p "$P"; HERE="$(cd "$(dirname "$0")" && pwd)"
cp "$1" "$P/a.swift"
# c: the tap on the speaker device's own stream instead of a mix of every app
sed 's/CATapDescription(stereoGlobalTapButExcludeProcesses: \[\])/CATapDescription(excludingProcesses: [], deviceUID: defaultOutputUID(), stream: 0)/' "$P/a.swift" > "$P/c.swift"
for v in a; do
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
sox "$P/g1.wav" "$P/l2.wav" "$P/ref.wav"
cat > "$P/engine.swift" <<'SW'
import AVFoundation
let f = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[1]))
let e = AVAudioEngine(), n = AVAudioPlayerNode()
e.attach(n); e.connect(n, to: e.mainMixerNode, format: f.processingFormat)
try e.start(); n.scheduleFile(f, at: nil); n.play()
Thread.sleep(forTimeInterval: Double(f.length) / f.processingFormat.sampleRate + 0.5)
SW
swiftc -O "$P/engine.swift" -o "$P/engine"
run() { # run <name> <player: sox|afplay> <tap: a|c|none>
  local n="$1" v="$3"
  AUDIODEV='BlackHole 16ch' rec -q -c 2 -r 48000 -b 16 "$P/$n-loop.wav" 2> "$P/$n-loop.err.txt" & local r=$!
  if [ "$v" != none ]; then
    rm -f "$P/in"; mkfifo "$P/in"; (sleep 40 > "$P/in") &
    open -n -a "$P/Tap$v.app" --stdin "$P/in" --stdout "$P/$n-tap.raw" --stderr "$P/$n-tap.err.txt"
  fi
  sleep 3
  if [ "$2" = sox ]; then AUDIODEV='BlackHole 16ch' play -q "$P/ref.wav" 2> "$P/$n-play.err.txt"; elif [ "$2" = engine ]; then "$P/engine" "$P/ref.wav" 2> "$P/$n-play.err.txt"; else afplay "$P/ref.wav" 2> "$P/$n-play.err.txt"; fi
  sleep 1; kill -INT $r; pkill -f 'Tap[ac].app'; wait $r; sleep 1
}
for k in 1 2 3; do run $k-sox sox a; run $k-afplay afplay a; run $k-engine engine a; done
"$RUNNER_TEMP/venv/bin/python" "$HERE/tap_probe.py" "$P" | tee "$P/result.txt"; cat "$P"/*.err.txt | sort | uniq -c | head -20
log show --last 3m --style compact --predicate 'process == "coreaudiod" AND (eventMessage CONTAINS[c] "overload" OR eventMessage CONTAINS[c] "skipping")' 2>/dev/null | cut -c1-200 | tail -12 | tee "$P/overload.txt"
