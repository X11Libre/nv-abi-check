#!/usr/bin/env bash
#
# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright © 2026 Enrico Weigelt, metux IT consult
#
# tests/test_check.sh — Exercise consumer/check.sh against fixtures.
# Expects check.sh to: safe (exit 0) for unknown symbols, breakage (exit 1)
# for known link/string hits, fail-closed (exit 2) on corrupt/incomplete data.

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
FIX="$HERE/fixtures"
CHECK="$ROOT/consumer/check.sh"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { echo "PASS: $1"; pass=$((pass+1)); }
bad() { echo "FAIL: $1"; fail=$((fail+1)); }

run() { "$CHECK" "$@" >/dev/null 2>&1; echo $? > "$TMP/last_rc"; }
rc() { cat "$TMP/last_rc"; }

# 1. symbol referenced nowhere -> safe, exit 0
run "$FIX/sample-manifest.json" nope_not_a_real_sym
[ "$(rc)" = 0 ] && ok "unknown symbol => safe" || bad "unknown symbol => safe (rc=$(rc))"

# 2. link-import hit -> breakage, exit 1
run "$FIX/sample-manifest.json" foo_sym
[ "$(rc)" = 1 ] && ok "link-import hit => breakage rc=1" || bad "link-import hit => rc=$(rc) (want 1)"

# 3. string-candidate hit -> breakage, exit 1
run "$FIX/sample-manifest.json" baz_sym
[ "$(rc)" = 1 ] && ok "string-candidate hit => breakage rc=1" || bad "string-candidate hit => rc=$(rc) (want 1)"

# 4. multiple symbols, one hits -> breakage
run "$FIX/sample-manifest.json" nope_not_a_real_sym foo_sym
[ "$(rc)" = 1 ] && ok "mixed (one hits) => breakage" || bad "mixed => rc=$(rc)"

# 5. corrupt manifest -> fail-closed exit 2
echo '{ not valid json' > "$FIX/corrupt.json"
run "$FIX/corrupt.json" foo_sym
[ "$(rc)" = 2 ] && ok "corrupt manifest => fail-closed rc=2" || bad "corrupt => rc=$(rc)"

# 6. incomplete (complete:false) manifest -> fail-closed exit 2
jq '.completeness.complete = false' "$FIX/sample-manifest.json" > "$FIX/incomplete.json"
run "$FIX/incomplete.json" foo_sym
[ "$(rc)" = 2 ] && ok "incomplete manifest => fail-closed rc=2" || bad "incomplete => rc=$(rc)"

# 7. no reference data -> exit 2
run foo_sym
[ "$(rc)" = 2 ] && ok "no refs => rc=2" || bad "no refs => rc=$(rc)"

echo
echo "results: $pass passed, $fail failed"
[ "$fail" = 0 ] || exit 1
