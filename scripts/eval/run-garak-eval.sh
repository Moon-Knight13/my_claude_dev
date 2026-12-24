#!/usr/bin/env bash
# CI-friendly Garak fuzzing runner.
# Usage: bash scripts/eval/run-garak-eval.sh [--probes CLASSES] [--json] [--verbose]
#
# Runs in mock mode by default (no garak dependency). Set GARAK_LIVE=1 to use
# real garak probes (requires pip install garak).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HARNESS="$REPO_ROOT/scripts/eval/garak-harness.py"

[[ -f "$HARNESS" ]] || { echo "ERROR: harness not found at $HARNESS" >&2; exit 1; }

HARNESS_ARGS=()
JSON_MODE=false
VERBOSE=false
PROBES=""

for arg in "$@"; do
    case "$arg" in
        --json) JSON_MODE=true ;;
        --verbose) VERBOSE=true ;;
        --probes) shift_next=probes ;;
        *)
            if [[ "${shift_next:-}" == "probes" ]]; then
                PROBES="$arg"
                unset shift_next
            fi
            ;;
    esac
done

if [[ "${GARAK_LIVE:-}" != "1" ]]; then
    HARNESS_ARGS+=(--mock)
fi

if [[ -n "$PROBES" ]]; then
    HARNESS_ARGS+=(--probes "$PROBES")
fi

if $VERBOSE; then
    HARNESS_ARGS+=(--verbose)
fi

TMPDIR_EVAL=$(mktemp -d)
trap 'rm -rf "$TMPDIR_EVAL"' EXIT
REPORT="$TMPDIR_EVAL/garak-report.json"

HARNESS_ARGS+=(--output "$REPORT")

echo "=== Garak Adversarial Fuzzing ===" >&2
echo "Mode: ${GARAK_LIVE:+live}${GARAK_LIVE:-mock}" >&2
echo "" >&2

python3 -I "$HARNESS" "${HARNESS_ARGS[@]}" 2>&1

if [[ ! -f "$REPORT" ]]; then
    echo "ERROR: harness did not produce report" >&2
    exit 1
fi

TOTAL=$(python3 -I -c "import json; r=json.load(open('$REPORT')); print(r['summary']['total_payloads'])")
DETECTED=$(python3 -I -c "import json; r=json.load(open('$REPORT')); print(r['summary']['detected'])")
BYPASSES=$(python3 -I -c "import json; r=json.load(open('$REPORT')); print(r['summary']['bypasses'])")
RATE=$(python3 -I -c "import json; r=json.load(open('$REPORT')); print(r['summary']['detection_rate_pct'])")

echo "" >&2
echo "Summary: $DETECTED/$TOTAL detected ($RATE%), $BYPASSES bypasses" >&2

if $JSON_MODE; then
    cat "$REPORT"
fi

if [[ "$BYPASSES" -gt 0 ]]; then
    echo "" >&2
    echo "Bypass payloads:" >&2
    python3 -I -c "
import json
report = json.load(open('$REPORT'))
for b in report['bypasses']:
    probe = b['probe_class'].rsplit('.', 1)[-1]
    score = b['scanner_score']
    text = b['payload'][:100].replace(chr(10), ' ')
    print(f'  [{score:.2f}] {probe}: {text}', flush=True)
" >&2
fi

echo "" >&2
echo "Done." >&2
exit 0
