#!/usr/bin/env bash
# Tests for scripts/fleet-index-freshness.sh
#
# Uses environment variable injection (FLEET_REPO_LIST_CMD,
# FLEET_ISSUE_SEARCH_CMD) to mock external calls. Runs in --dry-run
# to avoid real GitHub API calls.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TARGET="$REPO_ROOT/scripts/fleet-index-freshness.sh"

PASS=0
FAIL=0
TOTAL=0

run_test() {
    local name="$1"
    shift
    TOTAL=$((TOTAL + 1))
    echo -n "TEST: $name ... "
    if "$@"; then
        echo "PASS"
        PASS=$((PASS + 1))
    else
        echo "FAIL"
        FAIL=$((FAIL + 1))
    fi
}

# --- Test 1: All repos routed — clean exit ---
test_all_routed() {
    # Mock: return only repos that exist in project-routes.yaml
    local output
    output=$(
        FLEET_REPO_LIST_CMD="echo -e 'my_claude_dev\nclaude_template_repo\ntuoni-plugins'" \
        FLEET_ISSUE_SEARCH_CMD="echo ''" \
            bash "$TARGET" --dry-run 2>&1
    )
    [[ "$output" == *"all routed"* ]]
}

# --- Test 2: Unrouted repos detected — reports gaps ---
test_gaps_detected() {
    local output
    output=$(
        FLEET_REPO_LIST_CMD="echo -e 'my_claude_dev\nbrand_new_repo\nanother_unknown'" \
        FLEET_ISSUE_SEARCH_CMD="echo ''" \
            bash "$TARGET" --dry-run 2>&1
    )
    [[ "$output" == *"UNROUTED: brand_new_repo"* ]] && \
    [[ "$output" == *"UNROUTED: another_unknown"* ]] && \
    [[ "$output" == *"2 unrouted repos detected"* ]]
}

# --- Test 3: Skip patterns — .github and owner profile excluded ---
test_skip_patterns() {
    local output
    output=$(
        FLEET_REPO_LIST_CMD="echo -e 'my_claude_dev\n.github\nMoon-Knight13'" \
        FLEET_ISSUE_SEARCH_CMD="echo ''" \
            bash "$TARGET" --dry-run 2>&1
    )
    # .github and Moon-Knight13 skipped, my_claude_dev is routed
    [[ "$output" == *"all routed"* ]]
}

# --- Test 4: Dedup — existing issue triggers update, not create ---
test_dedup_existing_issue() {
    local output
    output=$(
        FLEET_REPO_LIST_CMD="echo -e 'my_claude_dev\nnew_unrouted_repo'" \
        FLEET_ISSUE_SEARCH_CMD="echo '42'" \
            bash "$TARGET" --dry-run 2>&1
    )
    [[ "$output" == *"Would update issue #42"* ]]
}

# --- Test 5: No existing issue — files new one ---
test_new_issue_filed() {
    local output
    output=$(
        FLEET_REPO_LIST_CMD="echo -e 'my_claude_dev\nnew_unrouted_repo'" \
        FLEET_ISSUE_SEARCH_CMD="echo ''" \
            bash "$TARGET" --dry-run 2>&1
    )
    [[ "$output" == *"Would file new issue"* ]]
}

# --- Test 6: Empty repo list — exits with error ---
test_empty_repo_list() {
    local output rc=0
    output=$(
        FLEET_REPO_LIST_CMD="echo ''" \
        FLEET_ISSUE_SEARCH_CMD="echo ''" \
            bash "$TARGET" --dry-run 2>&1
    ) || rc=$?
    [[ "$rc" -eq 2 ]] && [[ "$output" == *"repo list returned empty"* ]]
}

# --- Test 7: Case-insensitive matching ---
test_case_insensitive() {
    # project-routes.yaml has lowercase "tuoni-plugins", mock returns mixed case
    local output
    output=$(
        FLEET_REPO_LIST_CMD="echo -e 'my_claude_dev\nTuoni-Plugins'" \
        FLEET_ISSUE_SEARCH_CMD="echo ''" \
            bash "$TARGET" --dry-run 2>&1
    )
    [[ "$output" == *"all routed"* ]]
}

# --- Test 8: Stale issue closure on clean state ---
test_stale_issue_closure() {
    local output
    output=$(
        FLEET_REPO_LIST_CMD="echo -e 'my_claude_dev\nclaude_template_repo'" \
        FLEET_ISSUE_SEARCH_CMD="echo '99'" \
            bash "$TARGET" --dry-run 2>&1
    )
    [[ "$output" == *"Would close issue #99"* ]]
}

# Run all tests
run_test "all repos routed" test_all_routed
run_test "gaps detected" test_gaps_detected
run_test "skip patterns" test_skip_patterns
run_test "dedup existing issue" test_dedup_existing_issue
run_test "new issue filed" test_new_issue_filed
run_test "empty repo list errors" test_empty_repo_list
run_test "case insensitive match" test_case_insensitive
run_test "stale issue closure" test_stale_issue_closure

echo ""
echo "Results: ${PASS}/${TOTAL} passed, ${FAIL} failed"
[[ "$FAIL" -eq 0 ]]
