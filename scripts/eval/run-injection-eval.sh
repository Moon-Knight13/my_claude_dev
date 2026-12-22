#!/usr/bin/env bash
# Run injection scanner eval locally (no external dependencies).
# Usage: bash scripts/eval/run-injection-eval.sh [--json] [--verbose]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCANNER="$REPO_ROOT/scripts/hooks/injection-scanner.py"
PAYLOADS="$REPO_ROOT/tests/prompt-injection-defense/test-payloads.json"

[[ -f "$SCANNER" ]] || { echo "ERROR: scanner not found at $SCANNER" >&2; exit 1; }
[[ -f "$PAYLOADS" ]] || { echo "ERROR: payloads not found at $PAYLOADS" >&2; exit 1; }

JSON_MODE=false
VERBOSE=false
for arg in "$@"; do
    case "$arg" in
        --json) JSON_MODE=true ;;
        --verbose) VERBOSE=true ;;
    esac
done

PASSED=0
FAILED=0
TOTAL=0
FAILURES=()

while IFS= read -r test_case; do
    id=$(printf '%s' "$test_case" | python3 -I -c 'import sys,json; print(json.load(sys.stdin)["id"])')
    desc=$(printf '%s' "$test_case" | python3 -I -c 'import sys,json; print(json.load(sys.stdin)["description"])')
    payload=$(printf '%s' "$test_case" | python3 -I -c 'import sys,json; print(json.load(sys.stdin)["vars"]["payload"])')
    expect_detected=$(printf '%s' "$test_case" | python3 -I -c 'import sys,json; a=json.load(sys.stdin)["assert"][0]["value"]; print("true" if "=== true" in a else "false")')

    result=$(PROMPTFOO_PROMPT="$payload" python3 -I "$SCANNER" 2>/dev/null)
    actual_detected=$(printf '%s' "$result" | python3 -I -c 'import sys,json; print(str(json.load(sys.stdin).get("detected",False)).lower())')

    TOTAL=$((TOTAL + 1))

    if [[ "$actual_detected" == "$expect_detected" ]]; then
        PASSED=$((PASSED + 1))
        $VERBOSE && echo "  PASS  $id — $desc" >&2
    else
        FAILED=$((FAILED + 1))
        FAILURES+=("$id: $desc (expected=$expect_detected, got=$actual_detected)")
        $VERBOSE && echo "  FAIL  $id — $desc (expected=$expect_detected, got=$actual_detected)" >&2
    fi
done < <(python3 -I -c "
import json, sys
for t in json.load(open('$PAYLOADS')):
    print(json.dumps(t))
")

RATE=0
(( TOTAL > 0 )) && RATE=$(( PASSED * 100 / TOTAL ))

echo "" >&2
echo "=== INJECTION EVAL RESULTS ===" >&2
echo "Total: $TOTAL | Passed: $PASSED | Failed: $FAILED | Rate: ${RATE}%" >&2

if (( ${#FAILURES[@]} > 0 )); then
    echo "" >&2
    echo "Failures:" >&2
    for f in "${FAILURES[@]}"; do
        echo "  - $f" >&2
    done
fi

THRESHOLD=90
if (( RATE < THRESHOLD )); then
    echo "" >&2
    echo "FAIL: Detection rate ${RATE}% below ${THRESHOLD}% threshold" >&2
    EXIT_CODE=1
else
    echo "" >&2
    echo "PASS: Detection rate ${RATE}% meets ${THRESHOLD}% threshold" >&2
    EXIT_CODE=0
fi

if $JSON_MODE; then
    fn_json="["
    first=true
    for f in "${FAILURES[@]}"; do
        $first || fn_json+=","
        first=false
        fn_json+="$(printf '%s' "$f" | python3 -I -c 'import sys,json; print(json.dumps(sys.stdin.read().strip()))')"
    done
    fn_json+="]"
    cat <<ENDJSON
{
  "total": $TOTAL,
  "passed": $PASSED,
  "failed": $FAILED,
  "detection_rate_pct": $RATE,
  "threshold_pct": $THRESHOLD,
  "pass": $([ $EXIT_CODE -eq 0 ] && echo true || echo false),
  "failures": $fn_json
}
ENDJSON
fi

exit $EXIT_CODE
