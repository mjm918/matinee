#!/bin/bash
# Builds and prints only what is wrong. Use: scripts/check.sh [build|test] [more swift arguments]
cd "$(dirname "$0")/.."
what="${1:-build}"; shift
NO_COLOR=1 swift "$what" "$@" 2>&1 | sed $'s/\x1b\\[[0-9;]*m//g; s/\x1b\\]8;;[^\x1b]*\x1b\\\\//g' \
  | grep -E "error:|warning:|✘|recorded an issue|Expectation failed|Test run|tests? (passed|failed)|Compiling|Build complete|crash|Fatal" | grep -v "Failed frontend\|^Compiling\|swift-frontend" | cut -c1-420 | sort -u | head -60
exit "${PIPESTATUS[0]}"
