#!/usr/bin/env bash
# test-coverage.sh — test runner for mitre-coverage.sh
# Tests JSON output format, markdown output, edge cases, and caching.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
COVERAGE_SCRIPT="$REPO_ROOT/scripts/eval/mitre-coverage.sh"

PASS=0
FAIL=0
ERRORS=()

if ! command -v jq &>/dev/null; then
    echo "FATAL: jq required for test runner"
    exit 1
fi

if [ ! -f "$COVERAGE_SCRIPT" ]; then
    echo "FATAL: mitre-coverage.sh not found at $COVERAGE_SCRIPT"
    exit 1
fi

# ---------------------------------------------------------------------------
# Test helpers
# ---------------------------------------------------------------------------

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

assert_not_empty() {
    local test_id="$1" value="$2"
    if [ -n "$value" ]; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: value is empty"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: value is empty")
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

assert_gt() {
    local test_id="$1" threshold="$2" actual="$3"
    if [ "$actual" -gt "$threshold" ]; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected >$threshold got=$actual"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id: expected >$threshold got=$actual")
    fi
}

# ---------------------------------------------------------------------------
# Test: JSON output format
# ---------------------------------------------------------------------------
echo "=== JSON output format tests ==="

json_output=$("$COVERAGE_SCRIPT" json)

# Valid JSON
rc=0
echo "$json_output" | jq . >/dev/null 2>&1 || rc=$?
assert_exit_code "json-valid" "0" "$rc"

# Required top-level fields
assert_not_empty "json-has-covered" "$(echo "$json_output" | jq -r '.covered')"
assert_not_empty "json-has-covered-count" "$(echo "$json_output" | jq -r '.covered_count')"
assert_not_empty "json-has-total-attack" "$(echo "$json_output" | jq -r '.total_attack')"
assert_not_empty "json-has-benchmark-covered" "$(echo "$json_output" | jq -r '.benchmark_covered')"
assert_not_empty "json-has-coverage-pct" "$(echo "$json_output" | jq -r '.coverage_pct')"
assert_not_empty "json-has-gap-count" "$(echo "$json_output" | jq -r '.gap_count')"
assert_not_empty "json-has-details" "$(echo "$json_output" | jq -r '.details')"
assert_not_empty "json-has-gaps" "$(echo "$json_output" | jq -r '.gaps')"
assert_not_empty "json-has-generated" "$(echo "$json_output" | jq -r '.generated')"

# covered is array of T-codes
covered_type=$(echo "$json_output" | jq -r '.covered | type')
assert_eq "json-covered-is-array" "array" "$covered_type"

# covered entries match T-code format
invalid_tcodes=$(echo "$json_output" | jq -r '.covered[]' | grep -cvE '^T[0-9]{4}(\.[0-9]{3})?$' || true)
assert_eq "json-covered-tcode-format" "0" "$invalid_tcodes"

# covered_count matches array length
json_array_len=$(echo "$json_output" | jq '.covered | length')
json_count=$(echo "$json_output" | jq '.covered_count')
assert_eq "json-count-matches-array" "$json_array_len" "$json_count"

# total_attack > 0
total=$(echo "$json_output" | jq '.total_attack')
assert_gt "json-total-attack-positive" "0" "$total"

# benchmark_covered + gap_count = total_attack
bench_covered=$(echo "$json_output" | jq '.benchmark_covered')
gap_count=$(echo "$json_output" | jq '.gap_count')
expected_total=$((bench_covered + gap_count))
assert_eq "json-math-consistent" "$total" "$expected_total"

# coverage_pct is numeric string
pct=$(echo "$json_output" | jq -r '.coverage_pct')
rc=0
echo "$pct" | grep -qE '^[0-9]+\.[0-9]+$' || rc=$?
assert_exit_code "json-coverage-pct-numeric" "0" "$rc"

# ---------------------------------------------------------------------------
# Test: JSON details structure
# ---------------------------------------------------------------------------
echo ""
echo "=== JSON details structure tests ==="

# Details have required fields
detail_fields_ok=$(echo "$json_output" | jq '[.details[] | has("technique_id", "name", "sources")] | all')
assert_eq "json-details-fields" "true" "$detail_fields_ok"

# Detail sources are arrays
sources_type_ok=$(echo "$json_output" | jq '[.details[] | .sources | type == "array"] | all')
assert_eq "json-details-sources-arrays" "true" "$sources_type_ok"

# Gaps have required fields
gap_fields_ok=$(echo "$json_output" | jq '[.gaps[] | has("technique_id", "name")] | all')
assert_eq "json-gaps-fields" "true" "$gap_fields_ok"

# No overlap between covered and gap technique IDs
overlap=$(echo "$json_output" | jq '[.covered[] as $c | .gaps[] | select(.technique_id == $c)] | length')
assert_eq "json-no-covered-gap-overlap" "0" "$overlap"

# ---------------------------------------------------------------------------
# Test: known techniques present
# ---------------------------------------------------------------------------
echo ""
echo "=== Known technique detection tests ==="

# T1059.001 (PowerShell) is explicitly in skills — must be found
has_t1059_001=$(echo "$json_output" | jq '[.covered[] | select(. == "T1059.001")] | length')
assert_gt "detect-explicit-T1059.001" "0" "$has_t1059_001"

# T1003 (Credential Dumping) is explicitly in skills — must be found
has_t1003=$(echo "$json_output" | jq '[.covered[] | select(. == "T1003")] | length')
assert_gt "detect-explicit-T1003" "0" "$has_t1003"

# T1021.002 (SMB) should be found via name mapping
has_smb=$(echo "$json_output" | jq '[.covered[] | select(. == "T1021.002")] | length')
assert_gt "detect-name-mapped-smb" "0" "$has_smb"

# T1021.001 (RDP) should be found via name mapping
has_rdp=$(echo "$json_output" | jq '[.covered[] | select(. == "T1021.001")] | length')
assert_gt "detect-name-mapped-rdp" "0" "$has_rdp"

# T1558.003 (Kerberoasting) should be found via name mapping
has_kerb=$(echo "$json_output" | jq '[.covered[] | select(. == "T1558.003")] | length')
assert_gt "detect-name-mapped-kerberoast" "0" "$has_kerb"

# ---------------------------------------------------------------------------
# Test: generated timestamp format
# ---------------------------------------------------------------------------
echo ""
echo "=== Timestamp tests ==="

generated=$(echo "$json_output" | jq -r '.generated')
rc=0
echo "$generated" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' || rc=$?
assert_exit_code "json-timestamp-iso8601" "0" "$rc"

# ---------------------------------------------------------------------------
# Test: markdown output
# ---------------------------------------------------------------------------
echo ""
echo "=== Markdown output tests ==="

md_output=$("$COVERAGE_SCRIPT" markdown)

assert_contains "md-title" "# MITRE ATT&CK Coverage Matrix" "$md_output"
assert_contains "md-generated" "Generated:" "$md_output"
assert_contains "md-covered-heading" "## Covered Techniques" "$md_output"
assert_contains "md-gap-heading" "## Top Gap Techniques" "$md_output"
assert_contains "md-all-gaps-heading" "## All Gap Techniques" "$md_output"
assert_contains "md-table-header" "| Technique ID |" "$md_output"
assert_contains "md-known-technique" "T1059.001" "$md_output"
assert_contains "md-coverage-summary" "Coverage:" "$md_output"

# ---------------------------------------------------------------------------
# Test: cache command
# ---------------------------------------------------------------------------
echo ""
echo "=== Cache tests ==="

CACHE_TMP=$(mktemp -d)
MITRE_CACHE_DIR="$CACHE_TMP" "$COVERAGE_SCRIPT" cache >/dev/null

assert_eq "cache-file-exists" "true" "$([ -f "$CACHE_TMP/coverage.json" ] && echo true || echo false)"

# Cached JSON is valid
rc=0
jq . "$CACHE_TMP/coverage.json" >/dev/null 2>&1 || rc=$?
assert_exit_code "cache-valid-json" "0" "$rc"

# Cached JSON has same structure
cached_count=$(jq '.covered_count' "$CACHE_TMP/coverage.json")
assert_eq "cache-count-matches" "$json_count" "$cached_count"

rm -rf "$CACHE_TMP"

# ---------------------------------------------------------------------------
# Test: help output
# ---------------------------------------------------------------------------
echo ""
echo "=== Help tests ==="

help_output=$("$COVERAGE_SCRIPT" help)
assert_contains "help-usage" "Usage:" "$help_output"
assert_contains "help-json" "json" "$help_output"
assert_contains "help-markdown" "markdown" "$help_output"
assert_contains "help-cache" "cache" "$help_output"

# Default (no args) shows help
default_output=$("$COVERAGE_SCRIPT")
assert_contains "default-shows-help" "Usage:" "$default_output"

# ---------------------------------------------------------------------------
# Test: md alias
# ---------------------------------------------------------------------------
echo ""
echo "=== Alias tests ==="

md_alias=$("$COVERAGE_SCRIPT" md)
md_first_line=$(echo "$md_alias" | head -1)
assert_eq "md-alias-works" "# MITRE ATT&CK Coverage Matrix" "$md_first_line"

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
