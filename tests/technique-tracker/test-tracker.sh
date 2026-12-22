#!/usr/bin/env bash
# test-tracker.sh — test runner for technique-tracker.sh
# Tests log, query, report, and export subcommands.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$(cd "$SCRIPT_DIR/../../scripts/lib" && pwd)"
TRACKER="$LIB_DIR/technique-tracker.sh"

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
    export TRACKER_DATA_DIR="$TEST_DIR"
    export TRACKER_STORE="$TEST_DIR/outcomes.jsonl"
    export TRACKER_LOCK="$TEST_DIR/.outcomes.lock"
}

teardown_tmp() {
    rm -rf "$TEST_DIR"
    unset TRACKER_DATA_DIR TRACKER_STORE TRACKER_LOCK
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

assert_line_count() {
    local test_id="$1" expected="$2" actual_text="$3"
    local count
    if [ -z "$actual_text" ]; then
        count=0
    else
        count=$(echo "$actual_text" | wc -l | tr -d ' ')
    fi
    if [ "$expected" = "$count" ]; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected $expected lines got $count"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: expected $expected lines got $count")
    fi
}

# ---------------------------------------------------------------------------
# Test: log basic record
# ---------------------------------------------------------------------------
echo "=== Log tests ==="

setup_tmp
result=$("$TRACKER" log \
    --technique-id T1059.001 \
    --technique-name "PowerShell" \
    --target-host "dc01" \
    --target-os windows \
    --outcome success \
    --timestamp "2026-12-01T10:00:00Z" \
    --engagement-id "ENG-001" \
    --context "Reverse shell via encoded command" \
    --detection \
    --time 45)

assert_eq "log-basic-fields" "T1059.001" "$(echo "$result" | jq -r '.technique_id')"
assert_eq "log-outcome" "success" "$(echo "$result" | jq -r '.outcome')"
assert_eq "log-host" "dc01" "$(echo "$result" | jq -r '.target_host')"
assert_eq "log-os" "windows" "$(echo "$result" | jq -r '.target_os')"
assert_eq "log-engagement" "ENG-001" "$(echo "$result" | jq -r '.engagement_id')"
assert_eq "log-detection" "true" "$(echo "$result" | jq -r '.detection_observed')"
assert_eq "log-time" "45" "$(echo "$result" | jq -r '.time_to_complete_seconds')"
assert_eq "log-persisted" "1" "$(wc -l < "$TRACKER_STORE" | tr -d ' ')"
teardown_tmp

# Test: log without optional fields
setup_tmp
result=$("$TRACKER" log \
    --technique-id T1053 \
    --technique-name "Scheduled Task" \
    --target-host "web01" \
    --target-os linux \
    --outcome fail \
    --timestamp "2026-12-01T11:00:00Z")

assert_eq "log-no-optional-engagement" "null" "$(echo "$result" | jq -r '.engagement_id // "null"')"
assert_eq "log-no-optional-context" "null" "$(echo "$result" | jq -r '.context // "null"')"
assert_eq "log-default-detection" "false" "$(echo "$result" | jq -r '.detection_observed')"
assert_eq "log-default-time" "0" "$(echo "$result" | jq -r '.time_to_complete_seconds')"
teardown_tmp

# Test: log auto-timestamp
setup_tmp
result=$("$TRACKER" log \
    --technique-id T1059.001 \
    --technique-name "PowerShell" \
    --target-host "dc01" \
    --target-os windows \
    --outcome success)

ts=$(echo "$result" | jq -r '.timestamp')
assert_eq "log-auto-timestamp-format" "1" "$(echo "$ts" | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$')"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: log validation errors
# ---------------------------------------------------------------------------
echo ""
echo "=== Validation tests ==="

setup_tmp

# Missing required field
rc=0
"$TRACKER" log --technique-id T1059.001 --technique-name "PS" --target-host "h" --target-os windows 2>/dev/null || rc=$?
assert_exit_code "validate-missing-outcome" "1" "$rc"

# Invalid technique ID
rc=0
"$TRACKER" log --technique-id "INVALID" --technique-name "X" --target-host "h" --target-os windows --outcome success 2>/dev/null || rc=$?
assert_exit_code "validate-bad-technique-id" "1" "$rc"

# Invalid outcome
rc=0
"$TRACKER" log --technique-id T1059 --technique-name "X" --target-host "h" --target-os windows --outcome "bogus" 2>/dev/null || rc=$?
assert_exit_code "validate-bad-outcome" "1" "$rc"

# Invalid OS
rc=0
"$TRACKER" log --technique-id T1059 --technique-name "X" --target-host "h" --target-os "bsd" --outcome success 2>/dev/null || rc=$?
assert_exit_code "validate-bad-os" "1" "$rc"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: query
# ---------------------------------------------------------------------------
echo ""
echo "=== Query tests ==="

setup_tmp
# Seed data
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc01 --target-os windows --outcome success --timestamp "2026-12-01T10:00:00Z" --time 30 >/dev/null
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc02 --target-os windows --outcome fail --timestamp "2026-12-02T10:00:00Z" --time 10 >/dev/null
"$TRACKER" log --technique-id T1053 --technique-name "Scheduled Task" --target-host web01 --target-os linux --outcome success --timestamp "2026-12-03T10:00:00Z" --time 60 >/dev/null
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc03 --target-os windows --outcome partial --timestamp "2026-12-04T10:00:00Z" --detection --time 20 >/dev/null
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc01 --target-os windows --outcome blocked --timestamp "2026-12-05T10:00:00Z" --time 5 >/dev/null

# Query all
all_results=$("$TRACKER" query)
assert_line_count "query-all" "5" "$all_results"

# Filter by technique
tech_results=$("$TRACKER" query --technique-id T1059.001)
assert_line_count "query-by-technique" "4" "$tech_results"

# Filter by OS
os_results=$("$TRACKER" query --target-os linux)
assert_line_count "query-by-os" "1" "$os_results"

# Filter by outcome
outcome_results=$("$TRACKER" query --outcome success)
assert_line_count "query-by-outcome" "2" "$outcome_results"

# Filter by date range
date_results=$("$TRACKER" query --date-from "2026-12-02T00:00:00Z" --date-to "2026-12-04T23:59:59Z")
assert_line_count "query-by-date-range" "3" "$date_results"

# Filter by host
host_results=$("$TRACKER" query --target-host dc01)
assert_line_count "query-by-host" "2" "$host_results"

# Combined filters
combined=$("$TRACKER" query --technique-id T1059.001 --outcome success)
assert_line_count "query-combined" "1" "$combined"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: query on empty store
# ---------------------------------------------------------------------------
echo ""
echo "=== Empty store tests ==="

setup_tmp
empty_q=$("$TRACKER" query)
assert_eq "query-empty-store" "" "$empty_q"

empty_r=$("$TRACKER" report)
assert_contains "report-empty-store" "No records found" "$empty_r"

empty_j=$("$TRACKER" report --json)
assert_eq "report-empty-json" "[]" "$empty_j"

empty_e=$("$TRACKER" export)
assert_contains "export-empty-store" "No technique execution records found" "$empty_e"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: report
# ---------------------------------------------------------------------------
echo ""
echo "=== Report tests ==="

setup_tmp
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc01 --target-os windows --outcome success --timestamp "2026-12-01T10:00:00Z" --time 30 >/dev/null
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc02 --target-os windows --outcome fail --timestamp "2026-12-02T10:00:00Z" --time 10 >/dev/null
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc03 --target-os windows --outcome partial --timestamp "2026-12-03T10:00:00Z" --time 20 >/dev/null
"$TRACKER" log --technique-id T1053 --technique-name "Scheduled Task" --target-host web01 --target-os linux --outcome success --timestamp "2026-12-04T10:00:00Z" --time 60 >/dev/null

# Table report
table_output=$("$TRACKER" report)
assert_contains "report-table-header" "TECHNIQUE" "$table_output"
assert_contains "report-table-t1059" "T1059.001" "$table_output"
assert_contains "report-table-t1053" "T1053" "$table_output"

# JSON report
json_output=$("$TRACKER" report --json)
t1059_rate=$(echo "$json_output" | jq '.[] | select(.technique_id == "T1059.001") | .success_rate')
assert_eq "report-json-rate-t1059" "50" "$t1059_rate"

t1053_rate=$(echo "$json_output" | jq '.[] | select(.technique_id == "T1053") | .success_rate')
assert_eq "report-json-rate-t1053" "100" "$t1053_rate"

t1059_avg=$(echo "$json_output" | jq '.[] | select(.technique_id == "T1059.001") | .avg_time_seconds')
assert_eq "report-json-avg-time" "20" "$t1059_avg"

# Report with filter
filtered_report=$("$TRACKER" report --json --target-os windows)
tech_count=$(echo "$filtered_report" | jq 'length')
assert_eq "report-filtered-count" "1" "$tech_count"

teardown_tmp

# ---------------------------------------------------------------------------
# Test: export
# ---------------------------------------------------------------------------
echo ""
echo "=== Export tests ==="

setup_tmp
"$TRACKER" log --technique-id T1059.001 --technique-name "PowerShell" --target-host dc01 --target-os windows --outcome success --timestamp "2026-12-01T10:00:00Z" --time 30 >/dev/null
"$TRACKER" log --technique-id T1053 --technique-name "Scheduled Task" --target-host web01 --target-os linux --outcome success --timestamp "2026-12-02T10:00:00Z" --time 60 >/dev/null

export_output=$("$TRACKER" export --title "Test Report")
assert_contains "export-title" "# Test Report" "$export_output"
assert_contains "export-generated" "Generated:" "$export_output"
assert_contains "export-summary-table" "| Technique |" "$export_output"
assert_contains "export-t1059" "T1059.001" "$export_output"
assert_contains "export-t1053" "T1053" "$export_output"
assert_contains "export-detail-section" "## Per-Technique Detail" "$export_output"
assert_contains "export-success-rate" "Success rate" "$export_output"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: concurrent appends (flock)
# ---------------------------------------------------------------------------
echo ""
echo "=== Concurrency tests ==="

setup_tmp
for i in $(seq 1 10); do
    "$TRACKER" log \
        --technique-id T1059.001 \
        --technique-name "PowerShell" \
        --target-host "host-$i" \
        --target-os windows \
        --outcome success \
        --timestamp "2026-12-01T10:00:0${i}Z" \
        --time "$i" >/dev/null &
done
wait

line_count=$(wc -l < "$TRACKER_STORE" | tr -d ' ')
assert_eq "concurrent-append-count" "10" "$line_count"

valid_json=true
while IFS= read -r line; do
    if ! echo "$line" | jq . >/dev/null 2>&1; then
        valid_json=false
        break
    fi
done < "$TRACKER_STORE"
assert_eq "concurrent-valid-json" "true" "$valid_json"
teardown_tmp

# ---------------------------------------------------------------------------
# Test: help output
# ---------------------------------------------------------------------------
echo ""
echo "=== Help tests ==="

help_output=$("$TRACKER" help)
assert_contains "help-usage" "Usage:" "$help_output"
assert_contains "help-log" "log" "$help_output"
assert_contains "help-query" "query" "$help_output"
assert_contains "help-report" "report" "$help_output"
assert_contains "help-export" "export" "$help_output"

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
