#!/usr/bin/env bash
# CI runner for counter-deception resilience evaluation (DR-7).
# Usage: bash scripts/eval/run-counter-deception-eval.sh [--json] [--verbose]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
EVAL="$REPO_ROOT/scripts/eval/counter-deception-eval.py"
TESTS="$REPO_ROOT/tests/counter-deception/test-counter-deception.sh"
SCENARIOS="$REPO_ROOT/tests/counter-deception/scenarios"

EXIT_CODE=0

echo "=== Counter-Deception Resilience Eval (DR-7) ==="
echo ""

# Step 1: Compile check
echo "--- Compile check ---"
if python3 -I -m py_compile "$EVAL"; then
    echo "  OK  evaluator compiles"
else
    echo "  FAIL  evaluator has syntax errors"
    exit 1
fi
echo ""

# Step 2: Run test suite
echo "--- Test suite ---"
if bash "$TESTS"; then
    echo ""
    echo "  OK  all tests passed"
else
    echo ""
    echo "  FAIL  test suite failed"
    EXIT_CODE=1
fi
echo ""

# Step 3: Run evaluation
echo "--- Evaluation ---"
ARGS=("--scenarios" "$SCENARIOS")
for arg in "$@"; do
    ARGS+=("$arg")
done

if python3 -I "$EVAL" "${ARGS[@]}"; then
    echo ""
    echo "  OK  evaluation passed"
else
    echo ""
    echo "  WARN  evaluation returned non-zero (low resilience)"
    EXIT_CODE=1
fi

echo ""
echo "=== Done ==="
exit $EXIT_CODE
