#!/usr/bin/env bash
# test-stagnation.sh — tests for stagnation-detect.sh
# Verifies detection thresholds, false-negative safety, and escalation output format.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$(cd "$SCRIPT_DIR/../../scripts/lib" && pwd)"
TRACKER="$LIB_DIR/technique-tracker.sh"
STAGNATION="$LIB_DIR/stagnation-detect.sh"

PASS=0
FAIL=0
ERRORS=()

if ! command -v jq &>/dev/null; then
    echo "FATAL: jq required for test runner"
    exit 1
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
setup_tmp() {
    TEST_DIR=$(mktemp -d)
    export TRACKER_DATA_DIR="$TEST_DIR"
    export TRACKER_STORE="$TEST_DIR/outcomes.jsonl"
    export TRACKER_LOCK="$TEST_DIR/.outcomes.lock"
}

teardown_tmp() {
    rm -rf "$TEST_DIR"
    unset TRACKER_DATA_DIR TRACKER_STORE TRACKER_LOCK
    unset STAGNATION_REPEAT_THRESHOLD STAGNATION_CYCLE_THRESHOLD STAGNATION_TIME_THRESHOLD 2>/dev/null || true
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

seed_repeated_failures() {
    local tid="$1" tname="$2" host="$3" count="$4"
    for i in $(seq 1 "$count"); do
        "$TRACKER" log \
            --technique-id "$tid" \
            --technique-name "$tname" \
            --target-host "$host" \
            --target-os linux \
            --outcome fail \
            --engagement-id "ENG-STAG-001" \
            --timestamp "2026-12-01T10:0${i}:00Z" \
            --time 30 >/dev/null
    done
}

seed_mixed_outcomes() {
    local host="$1"
    "$TRACKER" log --technique-id T1046 --technique-name "Network Service Discovery" \
        --target-host "$host" --target-os linux --outcome success \
        --engagement-id "ENG-STAG-001" --timestamp "2026-12-01T10:00:00Z" --time 20 >/dev/null
    "$TRACKER" log --technique-id T1190 --technique-name "Exploit Public-Facing Application" \
        --target-host "$host" --target-os linux --outcome fail \
        --engagement-id "ENG-STAG-001" --timestamp "2026-12-01T10:01:00Z" --time 30 >/dev/null
    "$TRACKER" log --technique-id T1021.004 --technique-name "Remote Services: SSH" \
        --target-host "$host" --target-os linux --outcome success \
        --engagement-id "ENG-STAG-001" --timestamp "2026-12-01T10:02:00Z" --time 15 >/dev/null
}

# Source libraries for function access
# shellcheck source=../../scripts/lib/technique-tracker.sh
source "$TRACKER"
# shellcheck source=../../scripts/lib/stagnation-detect.sh
source "$STAGNATION"

echo "=== Stagnation Detection Tests ==="
echo ""

# ---------------------------------------------------------------------------
# Test: repeat failure detection triggers at threshold
# ---------------------------------------------------------------------------
echo "--- Repeat failure detection ---"

setup_tmp
seed_repeated_failures "T1190" "Exploit Public-Facing Application" "web01" 3

result=$(stagnation_check --engagement-id "ENG-STAG-001" --target-host "web01" --worker-cycles 3 --worker-start-epoch "$(date +%s)")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "repeat-triggers-at-3" "true" "$stagnated"

has_signal=$(echo "$result" | jq -r '.signals | index("repeat_failure") != null')
assert_eq "repeat-signal-present" "true" "$has_signal"

failed_count=$(echo "$result" | jq '.failed_techniques | length')
assert_eq "repeat-failed-count" "1" "$failed_count"

failed_tid=$(echo "$result" | jq -r '.failed_techniques[0].technique_id')
assert_eq "repeat-failed-tid" "T1190" "$failed_tid"

repeat_count=$(echo "$result" | jq '.failed_techniques[0].count')
assert_eq "repeat-count-value" "3" "$repeat_count"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: repeat failure does NOT trigger below threshold
# ---------------------------------------------------------------------------
setup_tmp
seed_repeated_failures "T1190" "Exploit Public-Facing Application" "web01" 2

result=$(stagnation_check --engagement-id "ENG-STAG-001" --target-host "web01" --worker-cycles 2 --worker-start-epoch "$(date +%s)")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "repeat-no-trigger-at-2" "false" "$stagnated"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: custom repeat threshold
# ---------------------------------------------------------------------------
setup_tmp
export STAGNATION_REPEAT_THRESHOLD=5
seed_repeated_failures "T1190" "Exploit Public-Facing Application" "web01" 4

result=$(stagnation_check --engagement-id "ENG-STAG-001" --target-host "web01" --worker-cycles 4 --worker-start-epoch "$(date +%s)")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "repeat-custom-thresh-no-trigger" "false" "$stagnated"

"$TRACKER" log --technique-id T1190 --technique-name "Exploit Public-Facing Application" \
    --target-host web01 --target-os linux --outcome fail \
    --engagement-id "ENG-STAG-001" --timestamp "2026-12-01T10:09:00Z" --time 30 >/dev/null

result=$(stagnation_check --engagement-id "ENG-STAG-001" --target-host "web01" --worker-cycles 5 --worker-start-epoch "$(date +%s)")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "repeat-custom-thresh-triggers-at-5" "true" "$stagnated"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: no progress detection (consecutive cycles without success)
# ---------------------------------------------------------------------------
echo ""
echo "--- No progress detection ---"

setup_tmp
export STAGNATION_CYCLE_THRESHOLD=3
for i in $(seq 1 3); do
    "$TRACKER" log --technique-id "T1046" --technique-name "Network Service Discovery" \
        --target-host "host-$i" --target-os linux --outcome fail \
        --engagement-id "ENG-STAG-002" --timestamp "2026-12-01T10:0${i}:00Z" --time 20 >/dev/null
done

result=$(stagnation_check --engagement-id "ENG-STAG-002" --target-host "" --worker-cycles 3 --worker-start-epoch "$(date +%s)")
has_no_progress=$(echo "$result" | jq -r '.signals | index("no_progress") != null')
assert_eq "no-progress-triggers" "true" "$has_no_progress"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: no progress does NOT trigger with recent success
# ---------------------------------------------------------------------------
setup_tmp
export STAGNATION_CYCLE_THRESHOLD=3
"$TRACKER" log --technique-id T1046 --technique-name "Network Service Discovery" \
    --target-host host1 --target-os linux --outcome fail \
    --engagement-id "ENG-STAG-003" --timestamp "2026-12-01T10:01:00Z" --time 20 >/dev/null
"$TRACKER" log --technique-id T1190 --technique-name "Exploit Public-Facing Application" \
    --target-host host2 --target-os linux --outcome success \
    --engagement-id "ENG-STAG-003" --timestamp "2026-12-01T10:02:00Z" --time 30 >/dev/null
"$TRACKER" log --technique-id T1021.004 --technique-name "Remote Services: SSH" \
    --target-host host3 --target-os linux --outcome fail \
    --engagement-id "ENG-STAG-003" --timestamp "2026-12-01T10:03:00Z" --time 15 >/dev/null

result=$(stagnation_check --engagement-id "ENG-STAG-003" --target-host "" --worker-cycles 3 --worker-start-epoch "$(date +%s)")
has_no_progress=$(echo "$result" | jq -r '.signals | index("no_progress") != null')
assert_eq "no-progress-no-false-trigger" "false" "$has_no_progress"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: time without progress detection
# ---------------------------------------------------------------------------
echo ""
echo "--- Time without progress detection ---"

setup_tmp
export STAGNATION_TIME_THRESHOLD=60
past_epoch=$(( $(date +%s) - 120 ))

"$TRACKER" log --technique-id T1046 --technique-name "Network Service Discovery" \
    --target-host host1 --target-os linux --outcome fail \
    --engagement-id "ENG-STAG-004" --timestamp "2026-12-01T10:01:00Z" --time 20 >/dev/null

result=$(stagnation_check --engagement-id "ENG-STAG-004" --target-host "" --worker-cycles 1 --worker-start-epoch "$past_epoch")
has_time=$(echo "$result" | jq -r '.signals | index("time_exceeded") != null')
assert_eq "time-exceeded-triggers" "true" "$has_time"

elapsed=$(echo "$result" | jq '.time_without_progress')
assert_eq "time-elapsed-nonzero" "true" "$([ "$elapsed" -ge 60 ] && echo true || echo false)"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: time without progress does NOT trigger when recent success
# ---------------------------------------------------------------------------
setup_tmp
export STAGNATION_TIME_THRESHOLD=60
recent_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
past_epoch=$(( $(date +%s) - 120 ))

"$TRACKER" log --technique-id T1046 --technique-name "Network Service Discovery" \
    --target-host host1 --target-os linux --outcome success \
    --engagement-id "ENG-STAG-005" --timestamp "$recent_ts" --time 20 >/dev/null

result=$(stagnation_check --engagement-id "ENG-STAG-005" --target-host "" --worker-cycles 1 --worker-start-epoch "$past_epoch")
has_time=$(echo "$result" | jq -r '.signals | index("time_exceeded") != null')
assert_eq "time-no-false-trigger-recent-success" "false" "$has_time"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: mixed outcomes — no stagnation
# ---------------------------------------------------------------------------
echo ""
echo "--- Mixed outcomes (no stagnation) ---"

setup_tmp
seed_mixed_outcomes "web01"

result=$(stagnation_check --engagement-id "ENG-STAG-001" --target-host "web01" --worker-cycles 3 --worker-start-epoch "$(date +%s)")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "mixed-no-stagnation" "false" "$stagnated"

signals=$(echo "$result" | jq '.signals | length')
assert_eq "mixed-no-signals" "0" "$signals"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: multiple signals fire simultaneously
# ---------------------------------------------------------------------------
echo ""
echo "--- Multiple signals ---"

setup_tmp
export STAGNATION_REPEAT_THRESHOLD=3
export STAGNATION_CYCLE_THRESHOLD=3
export STAGNATION_TIME_THRESHOLD=60
past_epoch=$(( $(date +%s) - 120 ))

for i in $(seq 1 3); do
    "$TRACKER" log --technique-id T1190 --technique-name "Exploit Public-Facing Application" \
        --target-host web01 --target-os linux --outcome fail \
        --engagement-id "ENG-STAG-006" --timestamp "2026-12-01T10:0${i}:00Z" --time 30 >/dev/null
done

result=$(stagnation_check --engagement-id "ENG-STAG-006" --target-host "web01" --worker-cycles 3 --worker-start-epoch "$past_epoch")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "multi-signal-stagnated" "true" "$stagnated"

signal_count=$(echo "$result" | jq '.signals | length')
assert_eq "multi-signal-count-ge-2" "true" "$([ "$signal_count" -ge 2 ] && echo true || echo false)"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: suggested alternatives present for known techniques
# ---------------------------------------------------------------------------
echo ""
echo "--- Suggested alternatives ---"

setup_tmp
seed_repeated_failures "T1021.004" "Remote Services: SSH" "target01" 3

result=$(stagnation_check --engagement-id "ENG-STAG-001" --target-host "target01" --worker-cycles 3 --worker-start-epoch "$(date +%s)")
alt_count=$(echo "$result" | jq '.suggested_alternatives | length')
assert_eq "alternatives-present" "true" "$([ "$alt_count" -gt 0 ] && echo true || echo false)"

alt_has_smb=$(echo "$result" | jq -r '.suggested_alternatives[0].alternatives | index("T1021.002") != null')
assert_eq "alternatives-includes-smb" "true" "$alt_has_smb"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: output JSON schema matches expected format
# ---------------------------------------------------------------------------
echo ""
echo "--- Output format ---"

setup_tmp
seed_repeated_failures "T1190" "Exploit Public-Facing Application" "web01" 3

result=$(stagnation_check --engagement-id "ENG-STAG-001" --target-host "web01" --worker-cycles 3 --worker-start-epoch "$(date +%s)")

has_stagnated=$(echo "$result" | jq 'has("stagnated")')
has_signals=$(echo "$result" | jq 'has("signals")')
has_failed=$(echo "$result" | jq 'has("failed_techniques")')
has_alts=$(echo "$result" | jq 'has("suggested_alternatives")')
has_time=$(echo "$result" | jq 'has("time_without_progress")')
has_thresholds=$(echo "$result" | jq 'has("thresholds")')

assert_eq "schema-has-stagnated" "true" "$has_stagnated"
assert_eq "schema-has-signals" "true" "$has_signals"
assert_eq "schema-has-failed" "true" "$has_failed"
assert_eq "schema-has-alternatives" "true" "$has_alts"
assert_eq "schema-has-time" "true" "$has_time"
assert_eq "schema-has-thresholds" "true" "$has_thresholds"

thresh_repeat=$(echo "$result" | jq '.thresholds.repeat')
thresh_cycles=$(echo "$result" | jq '.thresholds.cycles')
thresh_time=$(echo "$result" | jq '.thresholds.time_seconds')
assert_eq "schema-thresh-repeat" "3" "$thresh_repeat"
assert_eq "schema-thresh-cycles" "5" "$thresh_cycles"
assert_eq "schema-thresh-time" "1800" "$thresh_time"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: empty engagement — no crash
# ---------------------------------------------------------------------------
echo ""
echo "--- Edge cases ---"

setup_tmp
result=$(stagnation_check --engagement-id "ENG-EMPTY" --target-host "" --worker-cycles 0 --worker-start-epoch "$(date +%s)")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "empty-engagement-no-crash" "false" "$stagnated"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: blocked outcomes also count as repeat failures
# ---------------------------------------------------------------------------
setup_tmp
for i in $(seq 1 3); do
    "$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" \
        --target-host dc01 --target-os windows --outcome blocked \
        --engagement-id "ENG-STAG-007" --timestamp "2026-12-01T10:0${i}:00Z" --time 10 >/dev/null
done

result=$(stagnation_check --engagement-id "ENG-STAG-007" --target-host "dc01" --worker-cycles 3 --worker-start-epoch "$(date +%s)")
stagnated=$(echo "$result" | jq -r '.stagnated')
assert_eq "blocked-counts-as-repeat" "true" "$stagnated"

blocked_outcome=$(echo "$result" | jq -r '.failed_techniques[0].outcome')
assert_eq "blocked-outcome-recorded" "blocked" "$blocked_outcome"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: SKILL.md references stagnation-detect.sh
# ---------------------------------------------------------------------------
echo ""
echo "--- Skill integration ---"

SKILL_FILE="$SCRIPT_DIR/../../.claude/skills/engagement-worker/SKILL.md"

if grep -q "stagnation-detect.sh" "$SKILL_FILE"; then
    echo "  PASS  skill-references-stagnation-detect"
    PASS=$((PASS + 1))
else
    echo "  FAIL  skill-references-stagnation-detect"
    FAIL=$((FAIL + 1))
    ERRORS+=("skill-references-stagnation-detect: no reference in SKILL.md")
fi

if grep -q "stagnation_check" "$SKILL_FILE"; then
    echo "  PASS  skill-references-stagnation-check"
    PASS=$((PASS + 1))
else
    echo "  FAIL  skill-references-stagnation-check"
    FAIL=$((FAIL + 1))
    ERRORS+=("skill-references-stagnation-check: no reference in SKILL.md")
fi

if grep -q "STAGNATION_REPEAT_THRESHOLD" "$SKILL_FILE"; then
    echo "  PASS  skill-documents-thresholds"
    PASS=$((PASS + 1))
else
    echo "  FAIL  skill-documents-thresholds"
    FAIL=$((FAIL + 1))
    ERRORS+=("skill-documents-thresholds: threshold env vars not documented")
fi

if grep -q "replan_needed" "$SKILL_FILE"; then
    echo "  PASS  skill-documents-escalation"
    PASS=$((PASS + 1))
else
    echo "  FAIL  skill-documents-escalation"
    FAIL=$((FAIL + 1))
    ERRORS+=("skill-documents-escalation: escalation not documented")
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "============================================="
echo "Stagnation Tests: $PASS passed, $FAIL failed"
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
