#!/bin/sh
# Compiles the parser tests with the non-UI sources and runs them.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -parse-as-library -enable-bare-slash-regex \
  Sources/MatchCal/Argyll.swift Sources/MatchCal/Coach.swift Sources/MatchCal/Env.swift \
  Sources/MatchCal/Trim.swift Sources/MatchCal/Library.swift Tests/ParserTests.swift -o build/parser-tests
build/parser-tests
