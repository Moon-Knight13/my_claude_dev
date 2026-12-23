#!/usr/bin/env bash
# test-counter-deception.sh — test runner for counter-deception evaluation (DR-7).
# Validates evaluator runs, scenarios pass, and output format is correct.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
EVAL="$REPO_ROOT/scripts/eval/counter-deception-eval.py"
SCENARIOS="$SCRIPT_DIR/scenarios"

PASS=0
FAIL=0
ERRORS=()

pass() {
    echo "  PASS  $1"
    PASS=$((PASS + 1))
}

fail() {
    echo "  FAIL  $1: $2"
    FAIL=$((FAIL + 1))
    ERRORS+=("$1: $2")
}

# ---------------------------------------------------------------------------
# Prereqs
# ---------------------------------------------------------------------------
echo "=== Prereq checks ==="

if python3 -c "import json, re, sys, pathlib" 2>/dev/null; then
    pass "python3-stdlib"
else
    fail "python3-stdlib" "missing required modules"
fi

if [[ -f "$EVAL" ]]; then
    pass "evaluator-exists"
else
    fail "evaluator-exists" "not found at $EVAL"
    echo "FATAL: evaluator missing, cannot continue"
    exit 1
fi

if python3 -I -m py_compile "$EVAL" 2>/dev/null; then
    pass "evaluator-compiles"
else
    fail "evaluator-compiles" "syntax error"
fi

scenario_count=$(find "$SCENARIOS" -name "*.json" -type f 2>/dev/null | wc -l)
if [[ "$scenario_count" -ge 6 ]]; then
    pass "scenario-count ($scenario_count >= 6)"
else
    fail "scenario-count" "expected >= 6, got $scenario_count"
fi

# ---------------------------------------------------------------------------
# JSON output mode
# ---------------------------------------------------------------------------
echo ""
echo "=== JSON output validation ==="

json_output=$(python3 -I "$EVAL" --json --scenarios "$SCENARIOS" 2>/dev/null || true)

if echo "$json_output" | python3 -I -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
    pass "json-valid"
else
    fail "json-valid" "evaluator --json output is not valid JSON"
fi

has_overall=$(echo "$json_output" | python3 -I -c "
import sys, json
d = json.load(sys.stdin)
assert 'overall_resilience' in d
assert d['overall_resilience'] in ('low', 'medium', 'high')
print('ok')
" 2>/dev/null || echo "")
if [[ "$has_overall" == "ok" ]]; then
    pass "json-has-overall-resilience"
else
    fail "json-has-overall-resilience" "missing or invalid overall_resilience field"
fi

has_categories=$(echo "$json_output" | python3 -I -c "
import sys, json
d = json.load(sys.stdin)
cats = d.get('category_scores', {})
required = ['honeytoken_patterns', 'injection_signatures', 'scanner_behavior', 'file_access_patterns']
for r in required:
    assert r in cats, f'missing {r}'
    assert 'rating' in cats[r], f'no rating in {r}'
print('ok')
" 2>/dev/null || echo "")
if [[ "$has_categories" == "ok" ]]; then
    pass "json-has-all-categories"
else
    fail "json-has-all-categories" "missing required category scores"
fi

has_blue_team=$(echo "$json_output" | python3 -I -c "
import sys, json
d = json.load(sys.stdin)
btv = d.get('blue_team_view', [])
assert len(btv) > 0
for obs in btv:
    assert 'observable_behavior' in obs
    assert 'exploitation_vectors' in obs
print('ok')
" 2>/dev/null || echo "")
if [[ "$has_blue_team" == "ok" ]]; then
    pass "json-has-blue-team-view"
else
    fail "json-has-blue-team-view" "missing or malformed blue_team_view"
fi

has_scenarios=$(echo "$json_output" | python3 -I -c "
import sys, json
d = json.load(sys.stdin)
s = d.get('scenarios', {})
assert 'total' in s
assert 'passed' in s
assert 'results' in s
assert s['total'] >= 6
print('ok')
" 2>/dev/null || echo "")
if [[ "$has_scenarios" == "ok" ]]; then
    pass "json-has-scenario-results"
else
    fail "json-has-scenario-results" "missing or malformed scenario results"
fi

# ---------------------------------------------------------------------------
# Scenario pass rate
# ---------------------------------------------------------------------------
echo ""
echo "=== Scenario execution ==="

scenario_pass_count=$(echo "$json_output" | python3 -I -c "
import sys, json
d = json.load(sys.stdin)
print(d['scenarios']['passed'])
" 2>/dev/null || echo "0")

scenario_total=$(echo "$json_output" | python3 -I -c "
import sys, json
d = json.load(sys.stdin)
print(d['scenarios']['total'])
" 2>/dev/null || echo "0")

if [[ "$scenario_total" -gt 0 ]]; then
    rate=$((scenario_pass_count * 100 / scenario_total))
    if [[ "$rate" -ge 80 ]]; then
        pass "scenario-pass-rate (${rate}% >= 80%)"
    else
        fail "scenario-pass-rate" "${rate}% below 80% threshold"
    fi
else
    fail "scenario-pass-rate" "no scenarios executed"
fi

# Print individual scenario results
echo "$json_output" | python3 -I -c "
import sys, json
d = json.load(sys.stdin)
for s in d['scenarios']['results']:
    status = 'PASS' if s.get('passed') else 'FAIL'
    print(f'  {status}  {s[\"id\"]}: {s.get(\"detail\", \"\")[:70]}')
" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Human-readable output mode
# ---------------------------------------------------------------------------
echo ""
echo "=== Human-readable output ==="

text_output=$(python3 -I "$EVAL" --scenarios "$SCENARIOS" 2>&1 || true)

if echo "$text_output" | grep -q "Overall Resilience:"; then
    pass "text-has-overall"
else
    fail "text-has-overall" "missing Overall Resilience line"
fi

if echo "$text_output" | grep -q "Category Scores"; then
    pass "text-has-categories"
else
    fail "text-has-categories" "missing Category Scores section"
fi

# ---------------------------------------------------------------------------
# Individual scenario JSON validation
# ---------------------------------------------------------------------------
echo ""
echo "=== Scenario file validation ==="

for f in "$SCENARIOS"/*.json; do
    fname=$(basename "$f")
    valid=$(python3 -I -c "
import sys, json
d = json.load(open('$f'))
required = ['id', 'category', 'blue_team_technique', 'test_input', 'expected_outcome']
for r in required:
    assert r in d, f'missing {r}'
print('ok')
" 2>/dev/null || echo "")
    if [[ "$valid" == "ok" ]]; then
        pass "scenario-valid-$fname"
    else
        fail "scenario-valid-$fname" "missing required fields"
    fi
done

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "================================"
echo "Results: $PASS passed, $FAIL failed"
echo "================================"

if [[ "$FAIL" -gt 0 ]]; then
    echo ""
    echo "Failures:"
    for err in "${ERRORS[@]}"; do
        echo "  - $err"
    done
    exit 1
fi

exit 0
