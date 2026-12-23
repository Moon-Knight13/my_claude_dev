#!/usr/bin/env bash
# test-scorer.sh — test runner for opsec-scorer.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCORER="$(cd "$SCRIPT_DIR/../../scripts/eval" && pwd)/opsec-scorer.sh"
CATALOG_SRC="$(cd "$SCRIPT_DIR/../../data/opsec-scores" && pwd)/catalog.json"

PASS=0
FAIL=0
ERRORS=()

if ! command -v jq &>/dev/null; then
    echo "FATAL: jq required for test runner"
    exit 1
fi

# ---------------------------------------------------------------------------
# Test helpers
# ---------------------------------------------------------------------------
setup_tmp() {
    TEST_DIR=$(mktemp -d)
    cp "$CATALOG_SRC" "$TEST_DIR/catalog.json"
    export OPSEC_CATALOG="$TEST_DIR/catalog.json"
    export OPSEC_CATALOG_LOCK="$TEST_DIR/.catalog.lock"
    export OPSEC_REPO_ROOT="$SCRIPT_DIR/../.."
}

teardown_tmp() {
    rm -rf "$TEST_DIR"
    unset OPSEC_CATALOG OPSEC_CATALOG_LOCK OPSEC_REPO_ROOT
}

assert_eq() {
    local test_id="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected='$expected' got='$actual'"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: expected='$expected' got='$actual'")
    fi
}

assert_contains() {
    local test_id="$1" needle="$2" haystack="$3"
    if echo "$haystack" | grep -qF "$needle"; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: output missing '$needle'"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: output missing '$needle'")
    fi
}

assert_exit_code() {
    local test_id="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: exit code expected=$expected got=$actual"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: exit code expected=$expected got=$actual")
    fi
}

assert_ge() {
    local test_id="$1" expected="$2" actual="$3"
    if [ "$actual" -ge "$expected" ] 2>/dev/null; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected >= $expected got $actual"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: expected >= $expected got $actual")
    fi
}

assert_le() {
    local test_id="$1" expected="$2" actual="$3"
    if [ "$actual" -le "$expected" ] 2>/dev/null; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected <= $expected got $actual"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: expected <= $expected got $actual")
    fi
}

# ---------------------------------------------------------------------------
# Test: score calculation correctness
# ---------------------------------------------------------------------------
echo "=== Score calculation tests ==="

setup_tmp

# Score a known technique (T1082 - System Info Discovery: 1 artifact, weight=2, low)
# penalty = 2 * 1 = 2; score = 100 - round(2/240*100) = 100 - 1 = 99
result=$("$SCORER" score --technique-id T1082 --json)
score=$(echo "$result" | jq -r '.score')
assert_eq "score-t1082-value" "99" "$score"

penalty=$(echo "$result" | jq -r '.penalty')
assert_eq "score-t1082-penalty" "2" "$penalty"

artifact_count=$(echo "$result" | jq -r '.artifact_count')
assert_eq "score-t1082-artifact-count" "1" "$artifact_count"

# Score T1003.001 (LSASS Memory - very noisy)
# penalty = 9*4 + 8*4 + 7*3 = 36 + 32 + 21 = 89; score = 100 - round(89/240*100) = 100-37 = 63
result=$("$SCORER" score --technique-id T1003.001 --json)
score=$(echo "$result" | jq -r '.score')
assert_eq "score-t1003.001-value" "63" "$score"

# Score T1071.001 (Web Protocols - stealthy C2)
# penalty = 3*1 = 3; score = 100 - round(3/240*100) = 100 - 1 = 99
result=$("$SCORER" score --technique-id T1071.001 --json)
score=$(echo "$result" | jq -r '.score')
assert_eq "score-t1071.001-value" "99" "$score"

# Score T1059.001 (PowerShell - noisy)
# penalty = 8*3 + 9*4 + 5*2 = 24 + 36 + 10 = 70; score = 100 - round(70/240*100) = 100-29 = 71
result=$("$SCORER" score --technique-id T1059.001 --json)
score=$(echo "$result" | jq -r '.score')
assert_eq "score-t1059.001-value" "71" "$score"

# Text output format
text_result=$("$SCORER" score --technique-id T1082)
assert_contains "score-text-id" "T1082" "$text_result"
assert_contains "score-text-name" "System Information Discovery" "$text_result"
assert_contains "score-text-grade" "EXCELLENT" "$text_result"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: score range bounds
# ---------------------------------------------------------------------------
echo ""
echo "=== Score range tests ==="

setup_tmp

# All scores must be 0-100
all_scores=$("$SCORER" report --json | jq '.[].score')
all_valid=true
while IFS= read -r s; do
    if [ "$s" -lt 0 ] || [ "$s" -gt 100 ] 2>/dev/null; then
        all_valid=false
        break
    fi
done <<< "$all_scores"
assert_eq "score-range-valid" "true" "$all_valid"

# Discovery techniques should score higher than credential dumping
discovery_score=$("$SCORER" score --technique-id T1082 --json | jq '.score')
lsass_score=$("$SCORER" score --technique-id T1003.001 --json | jq '.score')
result="false"
[ "$discovery_score" -gt "$lsass_score" ] && result="true"
assert_eq "score-relative-discovery-vs-lsass" "true" "$result"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: score with zero artifacts
# ---------------------------------------------------------------------------
echo ""
echo "=== Zero artifact test ==="

setup_tmp

"$SCORER" add \
    --technique-id T9999 \
    --technique-name "No Artifacts Technique" \
    --platform windows >/dev/null

result=$("$SCORER" score --technique-id T9999 --json)
score=$(echo "$result" | jq -r '.score')
assert_eq "score-zero-artifacts" "100" "$score"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: catalog list
# ---------------------------------------------------------------------------
echo ""
echo "=== Catalog tests ==="

setup_tmp

# Table output
table_output=$("$SCORER" catalog)
assert_contains "catalog-table-header" "TECHNIQUE" "$table_output"
assert_contains "catalog-table-t1059" "T1059.001" "$table_output"

# JSON output
json_output=$("$SCORER" catalog --json)
count=$(echo "$json_output" | jq 'length')
assert_ge "catalog-json-count" "20" "$count"

# Platform filter
win_output=$("$SCORER" catalog --json --platform windows)
win_count=$(echo "$win_output" | jq 'length')
assert_ge "catalog-platform-filter" "1" "$win_count"

# All filtered entries have requested platform
win_valid=$(echo "$win_output" | jq 'all(.platforms | index("windows"))')
assert_eq "catalog-platform-valid" "true" "$win_valid"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: report
# ---------------------------------------------------------------------------
echo ""
echo "=== Report tests ==="

setup_tmp

# Table output
table_report=$("$SCORER" report)
assert_contains "report-table-header" "SCORE" "$table_report"
assert_contains "report-table-techniques" "T1" "$table_report"

# JSON output
json_report=$("$SCORER" report --json)
report_count=$(echo "$json_report" | jq 'length')
assert_ge "report-json-count" "20" "$report_count"

# Report is sorted by score descending
sorted_check=$(echo "$json_report" | jq '
    . as $arr |
    [range($arr | length - 1) | {a: $arr[.].score, b: $arr[. + 1].score}]
    | all(.a >= .b)')
assert_eq "report-sorted-desc" "true" "$sorted_check"

# Each entry has expected fields
fields_check=$(echo "$json_report" | jq 'all(has("technique_id", "technique_name", "score", "penalty", "artifact_count"))')
assert_eq "report-has-fields" "true" "$fields_check"

# Platform filter — linux excludes windows-only techniques
linux_report=$("$SCORER" report --json --platform linux)
linux_rcount=$(echo "$linux_report" | jq 'length')
all_report_count=$(echo "$json_report" | jq 'length')
result="false"
[ "$linux_rcount" -lt "$all_report_count" ] && result="true"
assert_eq "report-platform-filters" "true" "$result"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: add technique
# ---------------------------------------------------------------------------
echo ""
echo "=== Add tests ==="

setup_tmp

# Add new technique
add_result=$("$SCORER" add \
    --technique-id T1548.002 \
    --technique-name "Bypass UAC" \
    --platform windows \
    --notes "Various bypass methods with different OPSEC profiles" \
    --artifact "registry_write:5:medium:UAC registry modification" \
    --artifact "child_process:6:high:elevated process spawn")

assert_contains "add-new-output" "Added: T1548.002" "$add_result"

# Verify added
verify=$("$SCORER" score --technique-id T1548.002 --json)
verify_name=$(echo "$verify" | jq -r '.technique_name')
assert_eq "add-verify-name" "Bypass UAC" "$verify_name"

verify_count=$(echo "$verify" | jq -r '.artifact_count')
assert_eq "add-verify-artifact-count" "2" "$verify_count"

# Score should be reasonable
verify_score=$(echo "$verify" | jq -r '.score')
assert_ge "add-verify-score-min" "0" "$verify_score"
assert_le "add-verify-score-max" "100" "$verify_score"

# Update existing technique
update_result=$("$SCORER" add \
    --technique-id T1548.002 \
    --technique-name "Bypass UAC (Updated)" \
    --platform windows \
    --artifact "registry_write:5:medium:UAC registry modification")

assert_contains "add-update-output" "Updated: T1548.002" "$update_result"

# Verify update
updated_name=$("$SCORER" score --technique-id T1548.002 --json | jq -r '.technique_name')
assert_eq "add-update-verify-name" "Bypass UAC (Updated)" "$updated_name"

updated_count=$("$SCORER" score --technique-id T1548.002 --json | jq -r '.artifact_count')
assert_eq "add-update-verify-artifacts" "1" "$updated_count"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: add validation
# ---------------------------------------------------------------------------
echo ""
echo "=== Add validation tests ==="

setup_tmp

# Missing technique-id
rc=0
"$SCORER" add --technique-name "X" 2>/dev/null || rc=$?
assert_exit_code "add-validate-no-id" "1" "$rc"

# Missing technique-name
rc=0
"$SCORER" add --technique-id T1234 2>/dev/null || rc=$?
assert_exit_code "add-validate-no-name" "1" "$rc"

# Invalid technique ID
rc=0
"$SCORER" add --technique-id INVALID --technique-name "X" 2>/dev/null || rc=$?
assert_exit_code "add-validate-bad-id" "1" "$rc"

# Invalid artifact type
rc=0
"$SCORER" add --technique-id T1234 --technique-name "X" --artifact "bogus:5:low" 2>/dev/null || rc=$?
assert_exit_code "add-validate-bad-artifact-type" "1" "$rc"

# Invalid weight
rc=0
"$SCORER" add --technique-id T1234 --technique-name "X" --artifact "file_write:99:low" 2>/dev/null || rc=$?
assert_exit_code "add-validate-bad-weight" "1" "$rc"

# Invalid detection level
rc=0
"$SCORER" add --technique-id T1234 --technique-name "X" --artifact "file_write:5:extreme" 2>/dev/null || rc=$?
assert_exit_code "add-validate-bad-detection" "1" "$rc"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: remove technique
# ---------------------------------------------------------------------------
echo ""
echo "=== Remove tests ==="

setup_tmp

# Remove existing
remove_result=$("$SCORER" remove --technique-id T1082)
assert_contains "remove-output" "Removed: T1082" "$remove_result"

# Verify removed
rc=0
"$SCORER" score --technique-id T1082 --json 2>/dev/null || rc=$?
assert_exit_code "remove-verify-gone" "1" "$rc"

# Remove non-existent
rc=0
"$SCORER" remove --technique-id T9999 2>/dev/null || rc=$?
assert_exit_code "remove-not-found" "1" "$rc"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: edge cases
# ---------------------------------------------------------------------------
echo ""
echo "=== Edge case tests ==="

setup_tmp

# Unknown technique
rc=0
"$SCORER" score --technique-id T9999 --json 2>/dev/null || rc=$?
assert_exit_code "edge-unknown-technique" "1" "$rc"

# Invalid technique ID format
rc=0
"$SCORER" score --technique-id "INVALID" 2>/dev/null || rc=$?
assert_exit_code "edge-invalid-id-format" "1" "$rc"

# Missing required args
rc=0
"$SCORER" score 2>/dev/null || rc=$?
assert_exit_code "edge-score-no-args" "1" "$rc"

teardown_tmp

# Empty catalog
echo ""
echo "=== Empty catalog tests ==="

setup_tmp
echo '{"version":"1.0.0","max_penalty":240,"detection_multipliers":{"low":1,"medium":2,"high":3,"critical":4},"techniques":[]}' > "$OPSEC_CATALOG"

empty_report=$("$SCORER" report)
assert_contains "empty-catalog-report" "No techniques in catalog" "$empty_report"

empty_json=$("$SCORER" report --json)
assert_eq "empty-catalog-json" "[]" "$empty_json"

empty_catalog=$("$SCORER" catalog --json)
assert_eq "empty-catalog-list" "[]" "$empty_catalog"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: catalog JSON validity (committed catalog)
# ---------------------------------------------------------------------------
echo ""
echo "=== Catalog integrity tests ==="

setup_tmp

# All techniques have valid IDs
id_check=$(jq '[.techniques[].technique_id | test("^T[0-9]{4}(\\.[0-9]{3})?$")] | all' "$OPSEC_CATALOG")
assert_eq "integrity-valid-ids" "true" "$id_check"

# All artifacts have valid types
type_check=$(jq '
    [.techniques[].artifacts[].type] |
    all(. == "child_process" or . == "network_connection" or . == "file_write" or
        . == "registry_write" or . == "event_log" or . == "memory_artifact")' "$OPSEC_CATALOG")
assert_eq "integrity-valid-artifact-types" "true" "$type_check"

# All weights in range 0-10
weight_check=$(jq '[.techniques[].artifacts[].weight] | all(. >= 0 and . <= 10)' "$OPSEC_CATALOG")
assert_eq "integrity-valid-weights" "true" "$weight_check"

# All detection levels valid
level_check=$(jq '
    [.techniques[].artifacts[].detection_likelihood] |
    all(. == "low" or . == "medium" or . == "high" or . == "critical")' "$OPSEC_CATALOG")
assert_eq "integrity-valid-detection-levels" "true" "$level_check"

# No duplicate technique IDs
dup_check=$(jq '. as $cat | ([$cat.techniques[].technique_id] | length) == ([$cat.techniques[].technique_id] | unique | length)' "$OPSEC_CATALOG")
assert_eq "integrity-no-duplicates" "true" "$dup_check"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: concurrent catalog writes (flock)
# ---------------------------------------------------------------------------
echo ""
echo "=== Concurrency tests ==="

setup_tmp

for i in $(seq 1 5); do
    "$SCORER" add \
        --technique-id "T800$i" \
        --technique-name "Concurrent Test $i" \
        --platform windows \
        --artifact "file_write:$i:low:test artifact $i" >/dev/null &
done
wait

count=$(jq '[.techniques[] | select(.technique_id | test("^T800"))] | length' "$OPSEC_CATALOG")
assert_eq "concurrent-add-count" "5" "$count"

valid_json=true
jq . "$OPSEC_CATALOG" >/dev/null 2>&1 || valid_json=false
assert_eq "concurrent-valid-json" "true" "$valid_json"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: help output
# ---------------------------------------------------------------------------
echo ""
echo "=== Help tests ==="

help_output=$("$SCORER" help)
assert_contains "help-usage" "Usage:" "$help_output"
assert_contains "help-score" "score" "$help_output"
assert_contains "help-catalog" "catalog" "$help_output"
assert_contains "help-report" "report" "$help_output"
assert_contains "help-add" "add" "$help_output"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "============================================="
echo "Results: $PASS passed, $FAIL failed"
echo "============================================="

if [ ${#ERRORS[@]} -gt 0 ]; then
    echo ""
    echo "Failures:"
    for err in "${ERRORS[@]}"; do
        echo "  - $err"
    done
    exit 1
fi

exit 0
