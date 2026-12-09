#!/bin/bash
# After each Mac UI test: is Scribe's main process still running, and did macOS write a crash
# report for Scribe or its engine since it was installed? Either failing fails the step, with the
# report kept in $OUT/crashes. Usage: alive.sh <after-what>   (env: EXE OUT RUNNER_TEMP)
set -u
mkdir -p "$OUT/crashes"
bad=0
running() { ps -axo command | grep -F "$EXE" | grep -v -e grep -e '--type=' > /dev/null; }
# macOS writes a crash report a few seconds after the process dies: wait for it
if ! running; then for i in $(seq 1 20); do
  find "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -maxdepth 1 -type f -newer "$RUNNER_TEMP/installed.marker" 2>/dev/null | grep -q -i scribe && break; sleep 1
done; fi
new="$(find "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -maxdepth 1 -type f \
  -newer "$RUNNER_TEMP/installed.marker" 2>/dev/null | grep -i -E 'scribe|electron|python|transcrib' || true)"
if [ -n "$new" ]; then
  echo "::error::crash report after $1:"
  while IFS= read -r f; do
    echo "  $f"; cp "$f" "$OUT/crashes/" 2>/dev/null || sudo cp "$f" "$OUT/crashes/"
    # the crashing thread's first frames, readable in the log
    python3 - "$f" <<'PY' || true
import json, sys
t = open(sys.argv[1], encoding='utf-8', errors='replace').read()
try:
    d = json.loads(t.split('\n', 1)[1])
except Exception:
    print(t[:1500]); sys.exit()
th = d['threads'][d.get('faultingThread', 0)]
print('  ', d.get('exception'), 'thread', d.get('faultingThread'), th.get('name', ''))
for fr in th.get('frames', [])[:8]:
    img = d['usedImages'][fr['imageIndex']].get('name', '?')
    print('    ', img, fr.get('symbol', ''), fr.get('imageOffset'))
PY
  done <<< "$new"
  sudo chmod -R a+r "$OUT/crashes" 2>/dev/null
  bad=1
fi
if ! running; then
  echo "::error::Scribe is not running after $1"
  bad=1
fi
[ "$bad" = 0 ] && echo "Scribe running after $1, no crash report"
exit $bad
