#!/usr/bin/env bash
# stagnation-detect.sh — detect stuck engagement-worker loops.
# Consumes tracker_query from technique-tracker.sh (never modifies it).
# Sourced by engagement-worker after step 4.5 (technique logging).

set -euo pipefail

readonly _STAGNATION_DEFAULT_REPEAT=3
readonly _STAGNATION_DEFAULT_CYCLES=5
readonly _STAGNATION_DEFAULT_TIME=1800

_stagnation_require_tracker() {
    declare -f tracker_query &>/dev/null || {
        echo "ERROR: tracker_query not loaded — source technique-tracker.sh first" >&2
        return 1
    }
}

_stagnation_require_jq() {
    command -v jq &>/dev/null || {
        echo "ERROR: jq required" >&2
        return 1
    }
}

# ---------------------------------------------------------------------------
# Check 1: same technique + target + negative outcome repeated N+ times
# ---------------------------------------------------------------------------
_check_repeat_failures() {
    local engagement_id="$1" target_host="$2"
    local records repeated

    records=$(tracker_query --engagement-id "$engagement_id" --target-host "$target_host")
    [ -z "$records" ] && echo "[]" && return 0

    local thresh="${STAGNATION_REPEAT_THRESHOLD:-$_STAGNATION_DEFAULT_REPEAT}"
    repeated=$(echo "$records" | jq -s --argjson thresh "$thresh" '
        [.[] | select(.outcome == "fail" or .outcome == "blocked")]
        | group_by([.technique_id, .target_host, .outcome])
        | map(select(length >= $thresh))
        | map({
            technique_id: .[0].technique_id,
            technique_name: .[0].technique_name,
            target_host: .[0].target_host,
            outcome: .[0].outcome,
            count: length,
            last_attempt: (sort_by(.timestamp) | last | .timestamp)
        })')

    echo "$repeated"
}

# ---------------------------------------------------------------------------
# Check 2: N consecutive cycles without success/partial
# ---------------------------------------------------------------------------
_check_no_progress() {
    local engagement_id="$1" worker_cycle_count="$2"
    local records recent_successes

    local cycle_thresh="${STAGNATION_CYCLE_THRESHOLD:-$_STAGNATION_DEFAULT_CYCLES}"

    if [ "$worker_cycle_count" -lt "$cycle_thresh" ]; then
        echo "false"
        return 0
    fi

    records=$(tracker_query --engagement-id "$engagement_id")
    if [ -z "$records" ]; then
        echo "true"
        return 0
    fi

    recent_successes=$(echo "$records" | jq -s --argjson cycles "$worker_cycle_count" '
        sort_by(.timestamp)
        | .[-$cycles:]
        | [.[] | select(.outcome == "success" or .outcome == "partial")]
        | length')

    if [ "$recent_successes" -eq 0 ]; then
        echo "true"
    else
        echo "false"
    fi
}

# ---------------------------------------------------------------------------
# Check 3: wall-clock since last success exceeds threshold
# ---------------------------------------------------------------------------
_check_time_without_progress() {
    local engagement_id="$1" worker_start_epoch="$2"
    local records last_success_ts now_epoch elapsed

    records=$(tracker_query --engagement-id "$engagement_id" --outcome success)
    now_epoch=$(date +%s)

    if [ -z "$records" ]; then
        elapsed=$(( now_epoch - worker_start_epoch ))
    else
        last_success_ts=$(echo "$records" | jq -r '.timestamp' | sort | tail -1)
        local last_epoch
        last_epoch=$(date -d "$last_success_ts" +%s 2>/dev/null || date -j -f "%Y-%m-%dT%H:%M:%SZ" "$last_success_ts" +%s 2>/dev/null || echo "$worker_start_epoch")
        # Only count time within this worker session
        if [ "$last_epoch" -lt "$worker_start_epoch" ]; then
            elapsed=$(( now_epoch - worker_start_epoch ))
        else
            elapsed=$(( now_epoch - last_epoch ))
        fi
    fi

    local time_thresh="${STAGNATION_TIME_THRESHOLD:-$_STAGNATION_DEFAULT_TIME}"
    if [ "$elapsed" -ge "$time_thresh" ]; then
        echo "$elapsed"
    else
        echo "0"
    fi
}

# ---------------------------------------------------------------------------
# Suggest alternatives for failed techniques
# ---------------------------------------------------------------------------
_suggest_alternatives() {
    local failed_json="$1"

    echo "$failed_json" | jq '
        map(.technique_id) | unique | map(
            if . == "T1021.004" then {failed: ., alternatives: ["T1021.002", "T1021.006", "T1047"]}
            elif . == "T1021.002" then {failed: ., alternatives: ["T1021.006", "T1047", "T1021.004"]}
            elif . == "T1190" then {failed: ., alternatives: ["T1078.001", "T1566.001"]}
            elif . == "T1110.003" then {failed: ., alternatives: ["T1558.003", "T1003"]}
            elif . == "T1059.001" then {failed: ., alternatives: ["T1059.004", "T1059.006"]}
            elif . == "T1059.004" then {failed: ., alternatives: ["T1059.001", "T1059.006"]}
            elif . == "T1053.005" then {failed: ., alternatives: ["T1053.003", "T1543.003"]}
            elif . == "T1053.003" then {failed: ., alternatives: ["T1053.005", "T1543.003"]}
            else {failed: ., alternatives: []}
            end
        )'
}

# ---------------------------------------------------------------------------
# Main: stagnation_check — returns JSON verdict
# ---------------------------------------------------------------------------
# Usage: stagnation_check --engagement-id ID --target-host HOST \
#            --worker-cycles N --worker-start-epoch EPOCH
#
# Returns JSON: {stagnated: bool, signals: [...], failed_techniques: [...],
#                suggested_alternatives: [...], thresholds: {...}}
# ---------------------------------------------------------------------------
stagnation_check() {
    _stagnation_require_tracker
    _stagnation_require_jq

    local engagement_id="" target_host="" worker_cycles="0" worker_start_epoch=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --engagement-id)      engagement_id="$2"; shift 2 ;;
            --target-host)        target_host="$2"; shift 2 ;;
            --worker-cycles)      worker_cycles="$2"; shift 2 ;;
            --worker-start-epoch) worker_start_epoch="$2"; shift 2 ;;
            *)                    echo "ERROR: unknown option: $1" >&2; return 1 ;;
        esac
    done

    [ -z "$engagement_id" ] && { echo "ERROR: required: --engagement-id" >&2; return 1; }
    [ -z "$worker_start_epoch" ] && worker_start_epoch=$(date +%s)

    local signals=()
    local stagnated="false"

    local repeat_failures="[]"
    if [ -n "$target_host" ]; then
        repeat_failures=$(_check_repeat_failures "$engagement_id" "$target_host")
    fi
    local repeat_count
    repeat_count=$(echo "$repeat_failures" | jq 'length')
    if [ "$repeat_count" -gt 0 ]; then
        signals+=("repeat_failure")
        stagnated="true"
    fi

    local no_progress
    no_progress=$(_check_no_progress "$engagement_id" "$worker_cycles")
    if [ "$no_progress" = "true" ]; then
        signals+=("no_progress")
        stagnated="true"
    fi

    local time_elapsed
    time_elapsed=$(_check_time_without_progress "$engagement_id" "$worker_start_epoch")
    if [ "$time_elapsed" -gt 0 ]; then
        signals+=("time_exceeded")
        stagnated="true"
    fi

    local alternatives="[]"
    if [ "$stagnated" = "true" ] && [ "$repeat_count" -gt 0 ]; then
        alternatives=$(_suggest_alternatives "$repeat_failures")
    fi

    local signals_json
    if [ ${#signals[@]} -eq 0 ]; then
        signals_json="[]"
    else
        signals_json=$(printf '%s\n' "${signals[@]}" | jq -R . | jq -s .)
    fi

    local out_repeat="${STAGNATION_REPEAT_THRESHOLD:-$_STAGNATION_DEFAULT_REPEAT}"
    local out_cycles="${STAGNATION_CYCLE_THRESHOLD:-$_STAGNATION_DEFAULT_CYCLES}"
    local out_time="${STAGNATION_TIME_THRESHOLD:-$_STAGNATION_DEFAULT_TIME}"

    jq -n -c \
        --argjson stagnated "$stagnated" \
        --argjson signals "$signals_json" \
        --argjson failed "$repeat_failures" \
        --argjson alts "$alternatives" \
        --argjson repeat_thresh "$out_repeat" \
        --argjson cycle_thresh "$out_cycles" \
        --argjson time_thresh "$out_time" \
        --argjson time_elapsed "${time_elapsed:-0}" \
        '{
            stagnated: $stagnated,
            signals: $signals,
            failed_techniques: $failed,
            suggested_alternatives: $alts,
            time_without_progress: $time_elapsed,
            thresholds: {
                repeat: $repeat_thresh,
                cycles: $cycle_thresh,
                time_seconds: $time_thresh
            }
        }'
}

# ---------------------------------------------------------------------------
# CLI interface
# ---------------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-help}" in
        check)
            shift
            # Must source tracker first for CLI usage
            SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
            # shellcheck source=technique-tracker.sh
            source "$SCRIPT_DIR/technique-tracker.sh"
            stagnation_check "$@"
            ;;
        help|*)
            echo "Usage: stagnation-detect.sh check [options...]"
            echo ""
            echo "Options:"
            echo "  --engagement-id ID        Engagement identifier (required)"
            echo "  --target-host HOST        Current target hostname"
            echo "  --worker-cycles N         Completed work cycles this session"
            echo "  --worker-start-epoch SEC  Worker start time (unix epoch)"
            echo ""
            echo "Environment:"
            echo "  STAGNATION_REPEAT_THRESHOLD  Same technique+target+outcome repeats (default: 3)"
            echo "  STAGNATION_CYCLE_THRESHOLD   Cycles without progress (default: 5)"
            echo "  STAGNATION_TIME_THRESHOLD    Seconds without progress (default: 1800)"
            ;;
    esac
fi
