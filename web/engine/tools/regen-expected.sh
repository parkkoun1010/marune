#!/bin/bash
# Regenerates tests/fixtures/engine-final-py.json and engine-swift.json from the two reference implementations.
# Needs macOS with python3, swiftc and node. The Python model is not in this repository; pass its folder.
#
#   U0_DIR=<folder with U0 final.py> [SWIFT_ENGINE=<UsualWeekEngine.swift>] [COUNT=500] engine/tools/regen-expected.sh
#
# SWIFT_ENGINE defaults to the app's copy in this repository. Run from anywhere.
set -euo pipefail
cd "$(dirname "$0")"
: "${U0_DIR:?set U0_DIR to the folder that holds U0 final.py and model.py}"
SWIFT_ENGINE="${SWIFT_ENGINE:-../../../ios/Marune/AppCore/UsualWeek/UsualWeekEngine.swift}"
COUNT="${COUNT:-500}"
OUT=../../tests/fixtures
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT"

node generate-scenarios.mjs 1 "$COUNT" off > "$TMP/random-off.json"
node generate-scenarios.mjs 100001 "$COUNT" on > "$TMP/random-on.json"
node demo-scenarios.mjs off > "$TMP/demo-off.json"
node demo-scenarios.mjs on > "$TMP/demo-on.json"
node -e 'const fs=require("fs");const [a,b,o]=process.argv.slice(1);fs.writeFileSync(o,JSON.stringify([...JSON.parse(fs.readFileSync(a)),...JSON.parse(fs.readFileSync(b))]))' \
  "$TMP/random-off.json" "$TMP/demo-off.json" "$TMP/off.json"
node -e 'const fs=require("fs");const [a,b,o]=process.argv.slice(1);fs.writeFileSync(o,JSON.stringify([...JSON.parse(fs.readFileSync(a)),...JSON.parse(fs.readFileSync(b))]))' \
  "$TMP/random-on.json" "$TMP/demo-on.json" "$TMP/on.json"

U0_DIR="$U0_DIR" python3 -B oracle_final.py "$TMP/off.json" > "$TMP/python.json"
swiftc -O -o "$TMP/oracle" "$SWIFT_ENGINE" oracle-swift/main.swift
"$TMP/oracle" "$TMP/on.json" > "$TMP/swift.json"

PY_SHA="$(shasum -a 256 "$U0_DIR/final.py" "$U0_DIR/model.py" | awk '{print substr($1,1,16)}' | paste -sd/ -)"
SW_SHA="$(shasum -a 256 "$SWIFT_ENGINE" | awk '{print substr($1,1,16)}')"
node write-fixture.mjs "$TMP/off.json" "$TMP/python.json" "U0 final.py over model.py (flags off)" "sha256 $PY_SHA" > "$OUT/engine-final-py.json"
node write-fixture.mjs "$TMP/on.json" "$TMP/swift.json" "UsualWeekEngine.swift (deadlinesFromNow, coverOnce)" "sha256 $SW_SHA" > "$OUT/engine-swift.json"
node -e 'for (const f of process.argv.slice(1)) { const x = JSON.parse(require("fs").readFileSync(f)); const moves = x.cases.reduce((a, c) => a + c.steps.reduce((b, s) => b + s.moves.length, 0), 0); console.log(f.split("/").pop(), x.cases.length, "cases,", moves, "moves") }' \
  "$OUT/engine-final-py.json" "$OUT/engine-swift.json"
