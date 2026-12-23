#!/usr/bin/env bash
# test-beacon-entropy.sh — test beacon entropy analyzer with synthetic patterns.
set -euo pipefail

REPO_ROOT="${BEACON_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
ANALYZER="$REPO_ROOT/scripts/eval/beacon-entropy.py"
FIXTURES="$REPO_ROOT/tests/beacon-entropy/fixtures"

PASS=0
FAIL=0
TOTAL=0

_pass() { PASS=$((PASS + 1)); TOTAL=$((TOTAL + 1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL + 1)); TOTAL=$((TOTAL + 1)); echo "  FAIL: $1"; }

check_classification() {
    local fixture="$1" expected="$2"
    local result classification
    result=$(python3 "$ANALYZER" "$fixture" 2>&1) || { _fail "$fixture — analyzer error: $result"; return; }
    classification=$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['classification'])")
    if [ "$classification" = "$expected" ]; then
        _pass "classification=$classification ($fixture)"
    else
        _fail "expected=$expected got=$classification ($fixture)"
    fi
}

check_score_range() {
    local fixture="$1" lo="$2" hi="$3"
    local result score
    result=$(python3 "$ANALYZER" "$fixture" 2>&1) || { _fail "$fixture — analyzer error"; return; }
    score=$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['score'])")
    if [ "$score" -ge "$lo" ] && [ "$score" -le "$hi" ]; then
        _pass "score=$score in [$lo,$hi] ($fixture)"
    else
        _fail "score=$score not in [$lo,$hi] ($fixture)"
    fi
}

check_field_exists() {
    local fixture="$1" field="$2"
    local result
    result=$(python3 "$ANALYZER" "$fixture" 2>&1) || { _fail "$fixture — analyzer error"; return; }
    if echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); assert '$field' in d" 2>/dev/null; then
        _pass "field '$field' present ($fixture)"
    else
        _fail "field '$field' missing ($fixture)"
    fi
}

echo "=== Beacon Entropy Analyzer Tests ==="
echo ""

# --- py_compile check ---
echo "[compile]"
if python3 -m py_compile "$ANALYZER" 2>&1; then
    _pass "py_compile"
else
    _fail "py_compile"
fi
echo ""

# --- Fixed interval ---
echo "[fixed-interval]"
check_classification "$FIXTURES/fixed-interval.json" "fixed"
check_score_range "$FIXTURES/fixed-interval.json" 0 15
echo ""

# --- Low jitter ---
echo "[low-jitter]"
check_classification "$FIXTURES/low-jitter.json" "jittered"
check_score_range "$FIXTURES/low-jitter.json" 15 50
echo ""

# --- High jitter ---
echo "[high-jitter]"
check_score_range "$FIXTURES/high-jitter.json" 40 70
echo ""

# --- Random ---
echo "[random-intervals]"
check_classification "$FIXTURES/random-intervals.json" "random"
check_score_range "$FIXTURES/random-intervals.json" 70 100
echo ""

# --- Adaptive ---
echo "[adaptive-pattern]"
check_classification "$FIXTURES/adaptive-pattern.json" "adaptive"
check_score_range "$FIXTURES/adaptive-pattern.json" 30 70
echo ""

# --- Timestamp input ---
echo "[timestamps-input]"
check_score_range "$FIXTURES/timestamps-input.json" 15 60
echo ""

# --- Output structure ---
echo "[output-structure]"
check_field_exists "$FIXTURES/random-intervals.json" "version"
check_field_exists "$FIXTURES/random-intervals.json" "metrics"
check_field_exists "$FIXTURES/random-intervals.json" "score"
check_field_exists "$FIXTURES/random-intervals.json" "classification"
check_field_exists "$FIXTURES/random-intervals.json" "recommendations"
check_field_exists "$FIXTURES/random-intervals.json" "sample_count"
echo ""

# --- Metrics sub-fields ---
echo "[metrics-fields]"
for field in shannon_entropy autocorrelation_lag1 periodicity_score jitter_ratio coefficient_of_variation mean_interval min_interval max_interval; do
    result=$(python3 "$ANALYZER" "$FIXTURES/random-intervals.json")
    if echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); assert '$field' in d['metrics']" 2>/dev/null; then
        _pass "metrics.$field"
    else
        _fail "metrics.$field missing"
    fi
done
echo ""

# --- Stdin input ---
echo "[stdin-input]"
result=$(python3 "$ANALYZER" < "$FIXTURES/fixed-interval.json" 2>&1)
classification=$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['classification'])")
if [ "$classification" = "fixed" ]; then
    _pass "stdin input works"
else
    _fail "stdin input: expected=fixed got=$classification"
fi
echo ""

# --- Error handling ---
echo "[error-handling]"
if python3 "$ANALYZER" <<< '{"bad": true}' 2>/dev/null; then
    _fail "should reject missing intervals/timestamps"
else
    _pass "rejects invalid input"
fi

if python3 "$ANALYZER" <<< '{"intervals": [1]}' 2>/dev/null; then
    _fail "should reject single interval"
else
    _pass "rejects insufficient data"
fi
echo ""

# --- Metadata passthrough ---
echo "[metadata-passthrough]"
result=$(python3 "$ANALYZER" "$FIXTURES/fixed-interval.json")
if echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['metadata']['pattern'] == 'fixed'" 2>/dev/null; then
    _pass "metadata passed through"
else
    _fail "metadata not passed through"
fi
echo ""

# --- Score ordering (fixed < jittered < random) ---
echo "[score-ordering]"
score_fixed=$(python3 "$ANALYZER" "$FIXTURES/fixed-interval.json" | python3 -c "import json,sys; print(json.load(sys.stdin)['score'])")
score_jitter=$(python3 "$ANALYZER" "$FIXTURES/low-jitter.json" | python3 -c "import json,sys; print(json.load(sys.stdin)['score'])")
score_random=$(python3 "$ANALYZER" "$FIXTURES/random-intervals.json" | python3 -c "import json,sys; print(json.load(sys.stdin)['score'])")
if [ "$score_fixed" -lt "$score_jitter" ] && [ "$score_jitter" -lt "$score_random" ]; then
    _pass "fixed($score_fixed) < jittered($score_jitter) < random($score_random)"
else
    _fail "ordering: fixed=$score_fixed jittered=$score_jitter random=$score_random"
fi
echo ""

# --- Summary ---
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
