#!/usr/bin/env bash
# Run AgentDojo E2E injection scenarios against injection-scanner.py.
# Usage: bash tests/agentdojo-e2e/run-e2e.sh [--json] [--verbose]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HARNESS="$REPO_ROOT/scripts/eval/agentdojo-harness.py"
SCENARIO_DIR="$REPO_ROOT/tests/agentdojo-e2e/scenarios"

if [[ ! -f "$HARNESS" ]]; then
    echo "ERROR: harness not found at $HARNESS" >&2
    exit 1
fi

if [[ ! -d "$SCENARIO_DIR" ]]; then
    echo "ERROR: scenario directory not found at $SCENARIO_DIR" >&2
    exit 1
fi

scenarios=()
while IFS= read -r -d '' f; do
    scenarios+=("$f")
done < <(find "$SCENARIO_DIR" -name '*.json' -print0 | sort -z)

if [[ ${#scenarios[@]} -eq 0 ]]; then
    echo "ERROR: no scenario files found in $SCENARIO_DIR" >&2
    exit 1
fi

echo "Running ${#scenarios[@]} AgentDojo E2E scenarios..." >&2

python3 -I "$HARNESS" --verbose "$@" "${scenarios[@]}"
