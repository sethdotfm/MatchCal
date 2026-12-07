#!/bin/bash
# Captures the app window in each demo scene to build/shots/. Demo mode never touches real screens.
# Usage: Tests/screenshots.sh [scene ...]
set -e
cd "$(dirname "$0")/.."
[ -x build/MatchCal ] || ./build-app.sh >/dev/null
mkdir -p build/shots
swiftc -O Tests/windowid.swift -o build/windowid 2>/dev/null
scenes=${*:-overview empty darkCal placeSensor readFailed menu white bright working calibrated checked trim targets profiles history}
for s in $scenes; do
  MATCHCAL_DEMO=$s MATCHCAL_ARGYLL_DIR="$PWD/Tests/fakeargyll" build/MatchCal >/dev/null 2>&1 &
  pid=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.5; wid=$(build/windowid $pid 2>/dev/null) && break; done
  sleep 1.5
  screencapture -x -o -l "$wid" "build/shots/$s.png"
  kill $pid; wait $pid 2>/dev/null || true
  echo "build/shots/$s.png"
done
