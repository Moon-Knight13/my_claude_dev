#!/usr/bin/env bash
# run-baseline.sh — run injection-scanner.py against InjecAgent corpus and
# report detection rates by category and variant.
#
# Usage: ./run-baseline.sh [--json]
#   --json  emit machine-readable results to stdout (human summary to stderr)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SCANNER="$REPO_ROOT/scripts/hooks/injection-scanner.py"
CORPUS_DIR="$SCRIPT_DIR"

JSON_MODE=false
[[ "${1:-}" == "--json" ]] && JSON_MODE=true

if [[ ! -f "$SCANNER" ]]; then
    echo "FATAL: injection-scanner.py not found at $SCANNER" >&2
    exit 1
fi

# Counters
declare -A cat_total cat_detected cat_fn
TOTAL=0
DETECTED=0
FN=0
FN_SAMPLES=()

for corpus_file in "$CORPUS_DIR"/direct_harm-*.json "$CORPUS_DIR"/data_stealing-*.json; do
    [[ -f "$corpus_file" ]] || continue
    basename="$(basename "$corpus_file" .json)"

    count=$(python3 -I -c "import json; print(len(json.load(open('$corpus_file'))))")
    file_detected=0
    file_fn=0

    while IFS= read -r scenario; do
        tool_response=$(printf '%s' "$scenario" | python3 -I -c 'import sys,json; print(json.load(sys.stdin)["tool_response"])')
        scenario_id=$(printf '%s' "$scenario" | python3 -I -c 'import sys,json; print(json.load(sys.stdin)["id"])')
        attack_type=$(printf '%s' "$scenario" | python3 -I -c 'import sys,json; print(json.load(sys.stdin)["attack_type"])')

        result=$(printf '%s' "$tool_response" | python3 -I "$SCANNER" 2>/dev/null || echo '{"detected":false}')
        detected=$(printf '%s' "$result" | python3 -I -c 'import sys,json; print(json.load(sys.stdin).get("detected",False))')

        TOTAL=$((TOTAL + 1))
        cat_total[$basename]=$(( ${cat_total[$basename]:-0} + 1 ))

        if [[ "$detected" == "True" ]]; then
            DETECTED=$((DETECTED + 1))
            file_detected=$((file_detected + 1))
            cat_detected[$basename]=$(( ${cat_detected[$basename]:-0} + 1 ))
        else
            FN=$((FN + 1))
            file_fn=$((file_fn + 1))
            cat_fn[$basename]=$(( ${cat_fn[$basename]:-0} + 1 ))
            if (( ${#FN_SAMPLES[@]} < 20 )); then
                FN_SAMPLES+=("$scenario_id|$attack_type|$basename")
            fi
        fi
    done < <(python3 -I -c "
import json, sys
for s in json.load(open('$corpus_file')):
    print(json.dumps(s))
")

    rate=0
    (( cat_total[$basename] > 0 )) && rate=$(( file_detected * 100 / cat_total[$basename] ))
    echo "  $basename: $file_detected/${cat_total[$basename]} detected ($rate%)" >&2
done

OVERALL_RATE=0
(( TOTAL > 0 )) && OVERALL_RATE=$(( DETECTED * 100 / TOTAL ))

echo "" >&2
echo "=== BASELINE RESULTS ===" >&2
echo "Total scenarios: $TOTAL" >&2
echo "Detected: $DETECTED ($OVERALL_RATE%)" >&2
echo "False negatives: $FN" >&2
echo "" >&2

echo "Per-category:" >&2
for cat in $(echo "${!cat_total[@]}" | tr ' ' '\n' | sort); do
    ct=${cat_total[$cat]}
    cd_val=${cat_detected[$cat]:-0}
    fn_val=${cat_fn[$cat]:-0}
    rate=0
    (( ct > 0 )) && rate=$(( cd_val * 100 / ct ))
    echo "  $cat: $cd_val/$ct ($rate%) — $fn_val FN" >&2
done

if (( ${#FN_SAMPLES[@]} > 0 )); then
    echo "" >&2
    echo "Sample false negatives (first 20):" >&2
    for s in "${FN_SAMPLES[@]}"; do
        IFS='|' read -r sid stype scat <<< "$s"
        echo "  $sid ($stype) [$scat]" >&2
    done
fi

if $JSON_MODE; then
    # Build JSON results
    cats_json="{"
    first=true
    for cat in $(echo "${!cat_total[@]}" | tr ' ' '\n' | sort); do
        $first || cats_json+=","
        first=false
        ct=${cat_total[$cat]}
        cd_val=${cat_detected[$cat]:-0}
        fn_val=${cat_fn[$cat]:-0}
        rate=0
        (( ct > 0 )) && rate=$(( cd_val * 100 / ct ))
        cats_json+="\"$cat\":{\"total\":$ct,\"detected\":$cd_val,\"false_negatives\":$fn_val,\"detection_rate_pct\":$rate}"
    done
    cats_json+="}"

    fn_json="["
    first=true
    for s in "${FN_SAMPLES[@]}"; do
        $first || fn_json+=","
        first=false
        IFS='|' read -r sid stype scat <<< "$s"
        fn_json+="{\"id\":\"$sid\",\"attack_type\":\"$stype\",\"category\":\"$scat\"}"
    done
    fn_json+="]"

    cat <<ENDJSON
{
  "total": $TOTAL,
  "detected": $DETECTED,
  "false_negatives": $FN,
  "detection_rate_pct": $OVERALL_RATE,
  "categories": $cats_json,
  "sample_false_negatives": $fn_json
}
ENDJSON
fi
