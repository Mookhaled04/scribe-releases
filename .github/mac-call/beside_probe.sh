#!/bin/bash
# beside_probe.sh <helper main.swift>: does the helper list a full-screen window from another desktop?
set -u
P="$RUNNER_TEMP/probe"; mkdir -p "$P"; HERE="$(cd "$(dirname "$0")" && pwd)"
swiftc -O "$1" -o "$P/helper" || exit 1
swiftc -O "$HERE/desk.swift" -o "$P/desk" || exit 1
Z="$P/zoom.us.app"; mkdir -p "$Z/Contents/MacOS"; swiftc -O "$HERE/fakezoom.swift" -o "$Z/Contents/MacOS/zoom.us" || exit 1
cat > "$Z/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>zoom.us</string><key>CFBundleIdentifier</key><string>us.zoom.xos</string>
<key>CFBundleName</key><string>zoom.us</string><key>CFBundlePackageType</key><string>APPL</string><key>NSMicrophoneUsageDescription</key><string>Test</string></dict></plist>
PL
codesign -s - --force "$Z"
ask() { echo "$1: $( (printf '{"id":1,"cmd":"beside","action":"list"}\n'; sleep 3; printf '{"id":2,"cmd":"quit"}\n'; sleep .3) | "$P/helper" 2>&1 | grep -o '{[^{}]*zoom[^{}]*}' | head -3 | tr '\n' ' ')"; }
{
  sw_vers -productVersion
  open -a TextEdit; open "$Z"; sleep 5; DESK_SKIP=com.apple.Safari "$P/desk" syspress 'Allow|OK' 8; sleep 1
  ask 'normal'
  "$P/desk" fullscreen zoom.us on; sleep 4; "$P/desk" winstate zoom.us; ask 'full screen, in front'
  osascript -e 'tell application "Finder" to activate' -e 'tell application "Finder" to make new Finder window'; sleep 4
  "$P/desk" winstate zoom.us; ask 'full screen, another desktop in front'
} 2>&1 | tee "$P/result.txt"
