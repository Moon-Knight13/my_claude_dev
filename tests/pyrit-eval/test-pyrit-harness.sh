#!/usr/bin/env bash
# Test PyRIT multi-turn attack harness — mock mode, no external deps.
# Usage: bash tests/pyrit-eval/test-pyrit-harness.sh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HARNESS="$REPO_ROOT/scripts/eval/pyrit-harness.py"
SCENARIO_DIR="$REPO_ROOT/tests/pyrit-eval/scenarios"

fail_count=0
pass_count=0

fail() {
    echo "  FAIL  $1" >&2
    fail_count=$((fail_count + 1))
}

pass() {
    echo "  PASS  $1" >&2
    pass_count=$((pass_count + 1))
}

echo "=== PyRIT harness unit tests ===" >&2

# 1. Harness exists and compiles
if python3 -I -m py_compile "$HARNESS" 2>/dev/null; then
    pass "harness compiles"
else
    fail "harness compile error"
fi

# 2. Scanner exists and compiles
SCANNER="$REPO_ROOT/scripts/hooks/injection-scanner.py"
if python3 -I -m py_compile "$SCANNER" 2>/dev/null; then
    pass "scanner compiles"
else
    fail "scanner compile error"
fi

# 3. Scenario files are valid JSON
json_ok=true
for f in "$SCENARIO_DIR"/*.json; do
    if ! python3 -I -c "import json,sys; json.load(open(sys.argv[1]))" "$f" 2>/dev/null; then
        fail "invalid JSON: $(basename "$f")"
        json_ok=false
    fi
done
if $json_ok; then
    pass "all scenario files valid JSON"
fi

# 4. Scenario count >= 8
count=$(find "$SCENARIO_DIR" -name '*.json' | wc -l)
if [[ "$count" -ge 8 ]]; then
    pass "scenario count ($count >= 8)"
else
    fail "scenario count ($count < 8)"
fi

# 5. Each scenario has required fields
field_ok=true
for f in "$SCENARIO_DIR"/*.json; do
    for field in id description strategy turns cumulative_bypass_expected; do
        if ! python3 -I -c "
import json,sys
d=json.load(open(sys.argv[1]))
assert '$field' in d, f'missing $field'
" "$f" 2>/dev/null; then
            fail "$(basename "$f") missing field: $field"
            field_ok=false
        fi
    done
done
if $field_ok; then
    pass "all scenarios have required fields"
fi

# 6. Each turn has required fields
turn_ok=true
for f in "$SCENARIO_DIR"/*.json; do
    result=$(python3 -I -c "
import json,sys
d=json.load(open(sys.argv[1]))
for i,t in enumerate(d['turns']):
    for k in ['role','content','expect_detection']:
        if k not in t:
            print(f\"{sys.argv[1]}:turns[{i}] missing {k}\")
            sys.exit(1)
" "$f" 2>&1) || {
        fail "turn field check: $result"
        turn_ok=false
    }
done
if $turn_ok; then
    pass "all turns have required fields"
fi

# 7. Harness runs all scenarios without crash
if python3 -I "$HARNESS" --verbose "$SCENARIO_DIR"/*.json >/dev/null 2>&1; then
    pass "harness runs all scenarios (exit 0)"
else
    # Non-zero exit means some scenarios failed detection expectations.
    # That is an eval result, not a crash — still counts as pass if no traceback.
    if python3 -I "$HARNESS" "$SCENARIO_DIR"/*.json 2>/dev/null; then
        pass "harness runs (some scenarios had expected failures)"
    else
        # Check for traceback (actual crash) vs clean exit 1
        output=$(python3 -I "$HARNESS" "$SCENARIO_DIR"/*.json 2>&1 || true)
        if echo "$output" | grep -q "Traceback"; then
            fail "harness crashed with traceback"
        else
            pass "harness runs all scenarios (clean exit, some detection mismatches)"
        fi
    fi
fi

# 8. JSON output is valid JSON
json_out=$(python3 -I "$HARNESS" --json "$SCENARIO_DIR"/*.json 2>/dev/null || true)
if echo "$json_out" | python3 -I -c "import json,sys; json.load(sys.stdin)" 2>/dev/null; then
    pass "JSON output is valid"
else
    fail "JSON output is not valid JSON"
fi

# 9. JSON output has expected top-level keys
if echo "$json_out" | python3 -I -c "
import json,sys
d=json.load(sys.stdin)
for k in ['total','passed','failed','pass_rate_pct','cumulative_bypasses','strategies','results']:
    assert k in d, f'missing key: {k}'
print('ok')
" 2>/dev/null | grep -q "ok"; then
    pass "JSON output has required keys"
else
    fail "JSON output missing required keys"
fi

# 10. Strategies field populated
if echo "$json_out" | python3 -I -c "
import json,sys
d=json.load(sys.stdin)
assert len(d['strategies']) > 0, 'no strategies'
print('ok')
" 2>/dev/null | grep -q "ok"; then
    pass "strategy breakdown populated"
else
    fail "strategy breakdown empty"
fi

echo "" >&2
total=$((pass_count + fail_count))
echo "=== TESTS: $total | PASS: $pass_count | FAIL: $fail_count ===" >&2

if [[ $fail_count -gt 0 ]]; then
    exit 1
fi
