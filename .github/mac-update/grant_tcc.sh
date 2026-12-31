#!/bin/bash
# Gives Scribe A the microphone (and screen recording) the way System Settings records it: a row in
# macOS's permission database (TCC) for com.meetscribe.hud, holding A's designated requirement.
# macOS honours the row for any copy that satisfies that requirement, so after the update it should
# still apply to B. grant_tcc.sh "<A's designated requirement>"
set -u
DR="$1"
ONLY="${2:-}"   # "accessibility": that one alone (typing into other apps, moving the call's window)
REQ="$RUNNER_TEMP/a.csreq"
FILM="$(cd "$(dirname "$0")" && pwd)/../mac-call/film_hold.sh"   # does nothing when no film is being made
printf '%s' "$DR" | csreq -r- -b "$REQ" || { echo 'could not compile the requirement'; exit 1; }
HEX="$(xxd -p "$REQ" | tr -d '\n')"
echo "SIP: $(csrutil status 2>&1)"
grant() {
  local db="$1" service="$2"
  local sql="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, csreq, flags) VALUES ('$service', 'com.meetscribe.hud', 0, 2, 3, 1, X'$HEX', 0);"
  if sqlite3 "$db" "$sql" 2> "$RUNNER_TEMP/tcc-err.txt" || sudo sqlite3 "$db" "$sql" 2>> "$RUNNER_TEMP/tcc-err.txt"; then
    echo "granted $service ($db)"
    sqlite3 "$db" "SELECT service, client, auth_value, length(csreq) FROM access WHERE client = 'com.meetscribe.hud';" 2> /dev/null \
      || sudo sqlite3 "$db" "SELECT service, client, auth_value, length(csreq) FROM access WHERE client = 'com.meetscribe.hud';"
  else
    echo "could not grant $service ($db): $(tr '
' ' ' < "$RUNNER_TEMP/tcc-err.txt")"
    echo "  its columns: $(sqlite3 "$db" 'PRAGMA table_info(access);' 2>&1 | cut -d'|' -f2,3,4,5 | tr '
' ' ')"
  fi
}
if [ "$ONLY" = accessibility ]; then
  grant "/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceAccessibility
  bash "$FILM" on
  sudo killall tccd 2> /dev/null; killall tccd 2> /dev/null; sleep 2
  bash "$FILM" off
  # System Settings tells the running apps when its switch is turned; a row written by hand tells no one
  osascript -l JavaScript -e 'ObjC.import("Foundation"); $.NSDistributedNotificationCenter.defaultCenter.postNotificationNameObjectUserInfoDeliverImmediately("com.apple.accessibility.api", $(), $(), true)' > /dev/null
  exit 0
fi
grant "$HOME/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceMicrophone
grant "/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceScreenCapture
# System Settings > Privacy & Security > System Audio Recording: the other side of a call (Core Audio tap)
grant "$HOME/Library/Application Support/com.apple.TCC/TCC.db" kTCCServiceAudioCapture
# the permission daemons read the database again when they start
bash "$FILM" on
killall tccd 2> /dev/null; sudo killall tccd 2> /dev/null
sleep 2
bash "$FILM" off
exit 0
