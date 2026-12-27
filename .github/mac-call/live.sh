#!/bin/bash
# Gathers what each Mac UI step left so far (its log, failure screenshots, what was on screen,
# results) into $RUNNER_TEMP/live, uploaded after every step as live-<os>: a failure can be read
# while the run goes on, without waiting for the whole job to end. Usage: live.sh <step done>
set -u
L="$RUNNER_TEMP/live"; mkdir -p "$L/shots" "$L/tree"
cp "$OUT"/ui-*.log "$OUT"/*.txt "$L/" 2>/dev/null
cp "$OUT"/shots/fail-*.png "$OUT"/shots/perm-*.png "$L/shots/" 2>/dev/null
cp "$OUT"/tree/fail-*.txt "$OUT"/tree/perm-*.txt "$L/tree/" 2>/dev/null
cp "$OUT"/shots/p-*.png "$L/shots/" 2>/dev/null; cp -R "$OUT"/pen-[0-9] "$L/" 2>/dev/null
cp -R "$OUT/crashes" "$L/" 2>/dev/null
echo "$(date -u +%H:%M:%S) $1: $2" >> "$L/steps.txt"
exit 0
