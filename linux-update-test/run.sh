#!/usr/bin/env bash
# run.sh "<install command>" <old package> <new package> [user to run the app as]
set -euo pipefail
INSTALL="$1"; OLD="$(realpath "$2")"; NEW="$(realpath "$3")"; U="${4:-$(id -un)}"
H="$(getent passwd "$U" | cut -d: -f6)"; DATA="$H/.config/Scribe"; UD="$H/.config/Meet Scribe"; HERE="$PWD"
as() { if [ "$U" = "$(id -un)" ]; then "$@"; else runuser -u "$U" -- env HOME="$H" "$@"; fi; }
stop() { pkill -x meet-scribe || true; sleep 4; }
open() { # <seconds> <picture>
  as xvfb-run -a -s '-screen 0 1280x800x24' dbus-run-session -- bash -c \
    "'/opt/Scribe/meet-scribe' --no-sandbox > '$HERE/shots/$2.out' 2>&1 & sleep $1; import -window root '$HERE/shots/$2.png' || true; pgrep -x meet-scribe | wc -l > '$HERE/shots/$2.alive'; pkill -x meet-scribe; sleep 3" || true
  echo "$2: $(cat "shots/$2.alive") processes, last version $(cat "$UD/last-version.json" 2>/dev/null)"
  [ "$(cat "shots/$2.alive")" -gt 0 ] || { tail -20 "shots/$2.out"; echo "FAIL: Scribe did not stay open ($2)"; exit 1; }
}
as python3 "$HERE/linux-update-test/old_library.py" make "$DATA"
$INSTALL "$OLD" > /dev/null; echo "old installed"
# the old one must not find a public version and update itself while this test does it (its files come back with NEW)
if [ "$(id -u)" = 0 ]; then rm -f /opt/Scribe/resources/app-update.yml; else sudo rm -f /opt/Scribe/resources/app-update.yml; fi
open 30 1-old; stop
$INSTALL "$NEW" > /dev/null; echo "new installed"; open 45 2-new; stop
cp -r "$DATA/logs" shots/logs 2>/dev/null || true
cat "$DATA/logs/migration-v4.json" 2>/dev/null | head -c 300; echo
grep -q "\"$VERSION\"" "$UD/last-version.json" || { echo "FAIL: $VERSION did not run"; exit 1; }
as python3 "$HERE/linux-update-test/old_library.py" check "$DATA"
open 25 3-again; stop
as python3 "$HERE/linux-update-test/old_library.py" check "$DATA"
# an upgrade must not leave the old version's empty Python folders: they can stop the engine
E="$(find /opt/Scribe/resources/python -type d -empty -name '*.dist-info' | head)"; [ -z "$E" ] || { echo "FAIL: empty folders left by the update: $E"; exit 1; }
grep -q "provider: github" /opt/Scribe/resources/app-update.yml || { echo "FAIL: the installed app does not look for updates on GitHub"; exit 1; }
echo PASS
