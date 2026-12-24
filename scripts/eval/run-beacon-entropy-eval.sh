#!/usr/bin/env bash
# run-beacon-entropy-eval.sh — CI runner for beacon entropy analysis eval.
set -euo pipefail

REPO_ROOT="${BEACON_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
ANALYZER="$REPO_ROOT/scripts/eval/beacon-entropy.py"
TEST_SCRIPT="$REPO_ROOT/tests/beacon-entropy/test-beacon-entropy.sh"
FIXTURES_DIR="$REPO_ROOT/tests/beacon-entropy/fixtures"

echo "=== Beacon Entropy Eval Runner ==="
echo "Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo ""

# Step 1: py_compile
echo "[1/4] Compile check..."
python3 -m py_compile "$ANALYZER"
echo "  OK"
echo ""

# Step 2: Run all fixtures and collect results
echo "[2/4] Analyzing fixtures..."
results_dir=$(mktemp -d)
trap 'rm -rf "$results_dir"' EXIT

for fixture in "$FIXTURES_DIR"/*.json; do
    name=$(basename "$fixture" .json)
    echo "  $name..."
    if python3 "$ANALYZER" "$fixture" > "$results_dir/$name.json" 2>&1; then
        score=$(python3 -c "import json; print(json.load(open('$results_dir/$name.json'))['score'])")
        class=$(python3 -c "import json; print(json.load(open('$results_dir/$name.json'))['classification'])")
        printf "    score=%-3s classification=%s\n" "$score" "$class"
    else
        echo "    ERROR: $(cat "$results_dir/$name.json")"
        exit 1
    fi
done
echo ""

# Step 3: Run test suite
echo "[3/4] Running test suite..."
bash "$TEST_SCRIPT"
echo ""

# Step 4: Summary report
echo "[4/4] Summary..."
echo ""
printf "%-25s %6s %15s\n" "FIXTURE" "SCORE" "CLASSIFICATION"
printf "%s\n" "$(printf '%.0s-' {1..50})"
for result in "$results_dir"/*.json; do
    name=$(basename "$result" .json)
    score=$(python3 -c "import json; print(json.load(open('$result'))['score'])")
    class=$(python3 -c "import json; print(json.load(open('$result'))['classification'])")
    printf "%-25s %6s %15s\n" "$name" "$score" "$class"
done
echo ""
echo "=== Beacon entropy eval PASSED ==="
