#!/bin/bash
# Captures the app window in each demo scene to build/shots/. Demo mode never touches real screens.
# Usage: Tests/screenshots.sh [scene ...]
set -e
cd "$(dirname "$0")/.."
ARCHS=${ARCHS:-$(uname -m)} ./build-app.sh >/dev/null
rm -rf "${TMPDIR:-/tmp}/MatchCalDemo"
mkdir -p build/shots
# Window capture fails while the display sleeps.
caffeinate -u -t 180 & waker=$!
trap 'kill $waker 2>/dev/null' EXIT
sleep 1
swiftc -O Tests/windowid.swift -o build/windowid
scenes=${*:-overview empty expanded preflight darkCal placeSensor readFailed menu white bright working calibrated checked trim targets profiles history}
for s in $scenes; do
  MATCHCAL_DEMO=$s MATCHCAL_ARGYLL_DIR="$PWD/Tests/fakeargyll" build/MatchCal >/dev/null 2>&1 &
  pid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.5; wid=$(build/windowid $pid 2>/dev/null) && break; done
  sleep 1.5
  for _ in 1 2 3 4 5; do
    wid=$(build/windowid $pid) && screencapture -x -o -l "$wid" "build/shots/$s.png" 2>/dev/null && break
    sleep 1
  done
  kill $pid 2>/dev/null || true; wait $pid 2>/dev/null || true
  echo "build/shots/$s.png"
done
