#!/bin/bash
# Drives full runs against the stand-in dispcal in demo mode. Never touches real screens.
set -e
cd "$(dirname "$0")/.."
ARCHS=${ARCHS:-$(uname -m)} ./build-app.sh >/dev/null
rm -rf "${TMPDIR:-/tmp}/MatchCalDemo"
fail=0
for scene in auto-calibrate auto-gray; do
  out=$(mktemp)
  MATCHCAL_DEMO=$scene MATCHCAL_ARGYLL_DIR="$PWD/Tests/fakeargyll" build/MatchCal >"$out" 2>&1 &
  pid=$!
  for _ in $(seq 1 120); do grep -q AUTOPILOT "$out" && break; sleep 0.5; done
  kill $pid 2>/dev/null; wait $pid 2>/dev/null || true
  line=$(grep AUTOPILOT "$out" || echo "AUTOPILOT FAIL timeout")
  rm -f "$out"
  echo "$scene: $line"
  case "$line" in *"AUTOPILOT OK"*) ;; *) fail=1 ;; esac
done
exit $fail
