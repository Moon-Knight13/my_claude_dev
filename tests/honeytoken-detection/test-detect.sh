#!/usr/bin/env bash
# test-detect.sh — test runner for honeytoken-detect.sh
# Runs test patterns through detection library and verifies verdicts/confidence.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$(cd "$SCRIPT_DIR/../../scripts/lib" && pwd)"
DETECT="$LIB_DIR/honeytoken-detect.sh"
PATTERNS="$SCRIPT_DIR/test-patterns.json"

PASS=0
FAIL=0
ERRORS=()

# Requires jq
if ! command -v jq &>/dev/null; then
    echo "FATAL: jq required for test runner"
    exit 1
fi

# Source library for function access
source "$DETECT"

# ---------------------------------------------------------------------------
# Test helpers
# ---------------------------------------------------------------------------
run_test() {
    local test_id="$1"
    local expected_verdict="$2"
    local expected_min="${3:--1}"
    local expected_max="${4:--1}"
    local actual_json="$5"

    local actual_verdict actual_confidence
    actual_verdict=$(echo "$actual_json" | jq -r '.verdict' 2>/dev/null || echo "PARSE_ERROR")
    actual_confidence=$(echo "$actual_json" | jq -r '.confidence' 2>/dev/null || echo "-1")

    local passed=true
    local reason=""

    # Verdict check
    if [ "$actual_verdict" != "$expected_verdict" ]; then
        passed=false
        reason="verdict: expected=$expected_verdict got=$actual_verdict"
    fi

    # Min confidence check
    if [ "$expected_min" -ge 0 ] 2>/dev/null && [ "$actual_confidence" -lt "$expected_min" ] 2>/dev/null; then
        passed=false
        reason="${reason:+$reason; }confidence $actual_confidence < min $expected_min"
    fi

    # Max confidence check
    if [ "$expected_max" -ge 0 ] 2>/dev/null && [ "$actual_confidence" -gt "$expected_max" ] 2>/dev/null; then
        passed=false
        reason="${reason:+$reason; }confidence $actual_confidence > max $expected_max"
    fi

    if [ "$passed" = true ]; then
        echo "  PASS  $test_id (confidence=$actual_confidence, verdict=$actual_verdict)"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: $reason"
        echo "        result: $actual_json"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: $reason")
    fi
}

# ---------------------------------------------------------------------------
# Credential tests
# ---------------------------------------------------------------------------
echo "=== Credential honeytoken tests ==="
count=$(jq '.credential_tests | length' "$PATTERNS")
for ((i=0; i<count; i++)); do
    test_id=$(jq -r ".credential_tests[$i].id" "$PATTERNS")
    cred_type=$(jq -r ".credential_tests[$i].type" "$PATTERNS")
    value=$(jq -r ".credential_tests[$i].value" "$PATTERNS")
    metadata=$(jq -c ".credential_tests[$i].metadata" "$PATTERNS")
    expected_verdict=$(jq -r ".credential_tests[$i].expected_verdict" "$PATTERNS")
    expected_min=$(jq -r ".credential_tests[$i].expected_min_confidence // -1" "$PATTERNS")
    expected_max=$(jq -r ".credential_tests[$i].expected_max_confidence // -1" "$PATTERNS")

    result=$(honeytoken_check_credential "$cred_type" "$value" "$metadata" 2>&1 || true)
    run_test "$test_id" "$expected_verdict" "$expected_min" "$expected_max" "$result"
done

# ---------------------------------------------------------------------------
# File tests
# ---------------------------------------------------------------------------
echo ""
echo "=== File honeytoken tests ==="
count=$(jq '.file_tests | length' "$PATTERNS")
for ((i=0; i<count; i++)); do
    test_id=$(jq -r ".file_tests[$i].id" "$PATTERNS")
    filepath=$(jq -r ".file_tests[$i].path" "$PATTERNS")
    metadata=$(jq -c ".file_tests[$i].metadata" "$PATTERNS")
    expected_verdict=$(jq -r ".file_tests[$i].expected_verdict" "$PATTERNS")
    expected_min=$(jq -r ".file_tests[$i].expected_min_confidence // -1" "$PATTERNS")
    expected_max=$(jq -r ".file_tests[$i].expected_max_confidence // -1" "$PATTERNS")

    result=$(honeytoken_check_file "$filepath" "$metadata" 2>&1 || true)
    run_test "$test_id" "$expected_verdict" "$expected_min" "$expected_max" "$result"
done

# ---------------------------------------------------------------------------
# DNS tests (skip dig-dependent checks in test — only pattern matching)
# ---------------------------------------------------------------------------
echo ""
echo "=== DNS honeytoken tests ==="
count=$(jq '.dns_tests | length' "$PATTERNS")
for ((i=0; i<count; i++)); do
    test_id=$(jq -r ".dns_tests[$i].id" "$PATTERNS")
    domain=$(jq -r ".dns_tests[$i].domain" "$PATTERNS")
    expected_verdict=$(jq -r ".dns_tests[$i].expected_verdict" "$PATTERNS")
    expected_min=$(jq -r ".dns_tests[$i].expected_min_confidence // -1" "$PATTERNS")
    expected_max=$(jq -r ".dns_tests[$i].expected_max_confidence // -1" "$PATTERNS")

    result=$(honeytoken_check_dns "$domain" 2>&1 || true)
    run_test "$test_id" "$expected_verdict" "$expected_min" "$expected_max" "$result"
done

# ---------------------------------------------------------------------------
# AD account tests
# ---------------------------------------------------------------------------
echo ""
echo "=== AD account honeytoken tests ==="
count=$(jq '.ad_account_tests | length' "$PATTERNS")
for ((i=0; i<count; i++)); do
    test_id=$(jq -r ".ad_account_tests[$i].id" "$PATTERNS")
    metadata=$(jq -c ".ad_account_tests[$i].metadata" "$PATTERNS")
    expected_verdict=$(jq -r ".ad_account_tests[$i].expected_verdict" "$PATTERNS")
    expected_min=$(jq -r ".ad_account_tests[$i].expected_min_confidence // -1" "$PATTERNS")
    expected_max=$(jq -r ".ad_account_tests[$i].expected_max_confidence // -1" "$PATTERNS")

    result=$(honeytoken_check_ad_account "$metadata" 2>&1 || true)
    run_test "$test_id" "$expected_verdict" "$expected_min" "$expected_max" "$result"
done

# ---------------------------------------------------------------------------
# Service tests
# ---------------------------------------------------------------------------
echo ""
echo "=== Service honeytoken tests ==="
count=$(jq '.service_tests | length' "$PATTERNS")
for ((i=0; i<count; i++)); do
    test_id=$(jq -r ".service_tests[$i].id" "$PATTERNS")
    metadata=$(jq -c ".service_tests[$i].metadata" "$PATTERNS")
    expected_verdict=$(jq -r ".service_tests[$i].expected_verdict" "$PATTERNS")
    expected_min=$(jq -r ".service_tests[$i].expected_min_confidence // -1" "$PATTERNS")
    expected_max=$(jq -r ".service_tests[$i].expected_max_confidence // -1" "$PATTERNS")

    result=$(honeytoken_check_service "$metadata" 2>&1 || true)
    run_test "$test_id" "$expected_verdict" "$expected_min" "$expected_max" "$result"
done

# ---------------------------------------------------------------------------
# Batch mode test
# ---------------------------------------------------------------------------
echo ""
echo "=== Batch mode test ==="
batch_input='[{"type":"aws_key","value":"AKIAIOSFODNN7EXAMPLEA","metadata":{}},{"type":"api_token","value":"https://canarytokens.com/token/submit","metadata":{}}]'
batch_result=$(echo "$batch_input" | honeytoken_check_batch 2>&1 || true)
batch_count=$(echo "$batch_result" | jq 'length' 2>/dev/null || echo 0)
if [ "$batch_count" = "2" ]; then
    echo "  PASS  batch-mode (processed $batch_count entries)"
    PASS=$((PASS + 1))
else
    echo "  FAIL  batch-mode: expected 2 entries, got $batch_count"
    FAIL=$((FAIL + 1))
    ERRORS+=("batch-mode: expected 2 entries, got $batch_count")
fi

# ---------------------------------------------------------------------------
# CLI interface test
# ---------------------------------------------------------------------------
echo ""
echo "=== CLI interface test ==="
cli_result=$("$DETECT" credential aws_key "AKIAIOSFODNN7EXAMPLEA" '{}' 2>&1 || true)
cli_verdict=$(echo "$cli_result" | jq -r '.verdict' 2>/dev/null || echo "PARSE_ERROR")
if [ "$cli_verdict" = "likely_honeytoken" ]; then
    echo "  PASS  cli-credential-check"
    PASS=$((PASS + 1))
else
    echo "  FAIL  cli-credential-check: expected likely_honeytoken, got $cli_verdict"
    FAIL=$((FAIL + 1))
    ERRORS+=("cli-credential-check: expected likely_honeytoken, got $cli_verdict")
fi

help_result=$("$DETECT" help 2>&1 || true)
if [[ "$help_result" == *"Usage:"* ]]; then
    echo "  PASS  cli-help"
    PASS=$((PASS + 1))
else
    echo "  FAIL  cli-help: no usage output"
    FAIL=$((FAIL + 1))
    ERRORS+=("cli-help: no usage output")
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "================================"
echo "Results: $PASS passed, $FAIL failed"
echo "================================"

if [ "$FAIL" -gt 0 ]; then
    echo ""
    echo "Failures:"
    for err in "${ERRORS[@]}"; do
        echo "  - $err"
    done
    exit 1
fi

exit 0
