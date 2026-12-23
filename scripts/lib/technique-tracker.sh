#!/usr/bin/env bash
# technique-tracker.sh — technique success rate tracking library.
# JSONL append-only store with query, report, and export subcommands.
# Called from engagement-worker, technique-scoring threads, and CLI.

set -euo pipefail

TRACKER_DATA_DIR="${TRACKER_DATA_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/data/technique-outcomes}"
TRACKER_STORE="${TRACKER_STORE:-$TRACKER_DATA_DIR/outcomes.jsonl}"
TRACKER_LOCK="${TRACKER_LOCK:-$TRACKER_DATA_DIR/.outcomes.lock}"

readonly VALID_OUTCOMES="success fail partial blocked"
readonly VALID_OS="windows linux macos network unknown"
readonly TECHNIQUE_ID_REGEX='^T[0-9]{4}(\.[0-9]{3})?$'

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_tracker_die() {
    echo "ERROR: $*" >&2
    return 1
}

_tracker_require_jq() {
    command -v jq &>/dev/null || _tracker_die "jq required"
}

_tracker_validate_outcome() {
    local outcome="$1"
    local valid
    for valid in $VALID_OUTCOMES; do
        [ "$valid" = "$outcome" ] && return 0
    done
    _tracker_die "invalid outcome '$outcome' (valid: $VALID_OUTCOMES)"
}

_tracker_validate_os() {
    local os="$1"
    local valid
    for valid in $VALID_OS; do
        [ "$valid" = "$os" ] && return 0
    done
    _tracker_die "invalid target_os '$os' (valid: $VALID_OS)"
}

_tracker_validate_technique_id() {
    local tid="$1"
    [[ "$tid" =~ $TECHNIQUE_ID_REGEX ]] || _tracker_die "invalid technique_id '$tid' (expected T####[.###])"
}

_tracker_ensure_store() {
    mkdir -p "$(dirname "$TRACKER_STORE")"
    touch "$TRACKER_STORE"
}

_tracker_append_locked() {
    local line="$1"
    mkdir -p "$(dirname "$TRACKER_LOCK")"
    (
        flock -w 5 200 || _tracker_die "could not acquire lock"
        echo "$line" >> "$TRACKER_STORE"
    ) 200>"$TRACKER_LOCK"
}

# ---------------------------------------------------------------------------
# log — append a technique execution record
# ---------------------------------------------------------------------------
tracker_log() {
    _tracker_require_jq

    local technique_id="" technique_name="" target_host="" target_os=""
    local outcome="" timestamp="" engagement_id="" context=""
    local detection_observed="false" time_to_complete="0" opsec_score=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --technique-id)     technique_id="$2"; shift 2 ;;
            --technique-name)   technique_name="$2"; shift 2 ;;
            --target-host)      target_host="$2"; shift 2 ;;
            --target-os)        target_os="$2"; shift 2 ;;
            --outcome)          outcome="$2"; shift 2 ;;
            --timestamp)        timestamp="$2"; shift 2 ;;
            --engagement-id)    engagement_id="$2"; shift 2 ;;
            --context)          context="$2"; shift 2 ;;
            --detection)        detection_observed="true"; shift ;;
            --time)             time_to_complete="$2"; shift 2 ;;
            --opsec-score)      opsec_score="$2"; shift 2 ;;
            *)                  _tracker_die "unknown option: $1" ;;
        esac
    done

    [ -z "$technique_id" ] && _tracker_die "required: --technique-id"
    [ -z "$technique_name" ] && _tracker_die "required: --technique-name"
    [ -z "$target_host" ] && _tracker_die "required: --target-host"
    [ -z "$target_os" ] && _tracker_die "required: --target-os"
    [ -z "$outcome" ] && _tracker_die "required: --outcome"

    _tracker_validate_technique_id "$technique_id"
    _tracker_validate_outcome "$outcome"
    _tracker_validate_os "$target_os"

    [ -z "$timestamp" ] && timestamp="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    _tracker_ensure_store

    local record
    record=$(jq -n -c \
        --arg tid "$technique_id" \
        --arg tname "$technique_name" \
        --arg host "$target_host" \
        --arg os "$target_os" \
        --arg out "$outcome" \
        --arg ts "$timestamp" \
        --arg eid "$engagement_id" \
        --arg ctx "$context" \
        --argjson det "$detection_observed" \
        --argjson ttc "$time_to_complete" \
        --arg oscore "$opsec_score" \
        '{
            technique_id: $tid,
            technique_name: $tname,
            target_host: $host,
            target_os: $os,
            outcome: $out,
            timestamp: $ts,
            engagement_id: $eid,
            context: $ctx,
            detection_observed: $det,
            time_to_complete_seconds: $ttc
        } | if .engagement_id == "" then del(.engagement_id) else . end
          | if .context == "" then del(.context) else . end
          | if $oscore != "" then . + {opsec_score: ($oscore | tonumber)} else . end')

    _tracker_append_locked "$record"
    echo "$record"
}

# ---------------------------------------------------------------------------
# query — filter records from store
# ---------------------------------------------------------------------------
tracker_query() {
    _tracker_require_jq

    local technique_id="" target_os="" outcome="" date_from="" date_to=""
    local target_host="" engagement_id=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --technique-id)     technique_id="$2"; shift 2 ;;
            --target-os)        target_os="$2"; shift 2 ;;
            --outcome)          outcome="$2"; shift 2 ;;
            --date-from)        date_from="$2"; shift 2 ;;
            --date-to)          date_to="$2"; shift 2 ;;
            --target-host)      target_host="$2"; shift 2 ;;
            --engagement-id)    engagement_id="$2"; shift 2 ;;
            *)                  _tracker_die "unknown query option: $1" ;;
        esac
    done

    [ ! -f "$TRACKER_STORE" ] && return 0

    local filter="true"
    [ -n "$technique_id" ] && filter="$filter and .technique_id == \"$technique_id\""
    [ -n "$target_os" ] && filter="$filter and .target_os == \"$target_os\""
    [ -n "$outcome" ] && filter="$filter and .outcome == \"$outcome\""
    [ -n "$target_host" ] && filter="$filter and .target_host == \"$target_host\""
    [ -n "$engagement_id" ] && filter="$filter and .engagement_id == \"$engagement_id\""
    [ -n "$date_from" ] && filter="$filter and .timestamp >= \"$date_from\""
    [ -n "$date_to" ] && filter="$filter and .timestamp <= \"$date_to\""

    jq -c "select($filter)" "$TRACKER_STORE"
}

# ---------------------------------------------------------------------------
# report — summary table: technique, attempts, successes, rate, avg time
# ---------------------------------------------------------------------------
tracker_report() {
    _tracker_require_jq

    local format="table"
    local filter_args=()

    while [ $# -gt 0 ]; do
        case "$1" in
            --format)   format="$2"; shift 2 ;;
            --json)     format="json"; shift ;;
            *)          filter_args+=("$1"); shift ;;
        esac
    done

    local records
    records=$(tracker_query "${filter_args[@]+"${filter_args[@]}"}")

    if [ -z "$records" ]; then
        if [ "$format" = "json" ]; then
            echo "[]"
        else
            echo "No records found."
        fi
        return 0
    fi

    local report_json
    report_json=$(echo "$records" | jq -s '
        group_by(.technique_id) | map({
            technique_id: .[0].technique_id,
            technique_name: .[0].technique_name,
            attempts: length,
            successes: [.[] | select(.outcome == "success")] | length,
            partials: [.[] | select(.outcome == "partial")] | length,
            failures: [.[] | select(.outcome == "fail")] | length,
            blocked: [.[] | select(.outcome == "blocked")] | length,
            effective_successes: (
                ([.[] | select(.outcome == "success")] | length) +
                (([.[] | select(.outcome == "partial")] | length) * 0.5)
            ),
            success_rate: (
                (
                    ([.[] | select(.outcome == "success")] | length) +
                    (([.[] | select(.outcome == "partial")] | length) * 0.5)
                ) / length * 100 | round
            ),
            avg_time_seconds: (
                [.[] | .time_to_complete_seconds] | add / length | round
            ),
            detection_rate: (
                ([.[] | select(.detection_observed == true)] | length) / length * 100 | round
            )
        }) | sort_by(-.success_rate)')

    if [ "$format" = "json" ]; then
        echo "$report_json"
        return 0
    fi

    printf "%-14s %-25s %8s %8s %8s %8s %8s %8s %10s %10s\n" \
        "TECHNIQUE" "NAME" "ATTEMPTS" "SUCCESS" "PARTIAL" "FAIL" "BLOCKED" "RATE(%)" "AVG_TIME" "DETECT(%)"
    printf "%s\n" "$(printf '%.0s-' {1..120})"

    echo "$report_json" | jq -r '.[] | [
        .technique_id,
        (.technique_name | if length > 25 then .[:22] + "..." else . end),
        .attempts,
        .successes,
        .partials,
        .failures,
        .blocked,
        .success_rate,
        .avg_time_seconds,
        .detection_rate
    ] | @tsv' | while IFS=$'\t' read -r tid name att suc par fail blk rate avg det; do
        printf "%-14s %-25s %8s %8s %8s %8s %8s %7s%% %9ss %9s%%\n" \
            "$tid" "$name" "$att" "$suc" "$par" "$fail" "$blk" "$rate" "$avg" "$det"
    done
}

# ---------------------------------------------------------------------------
# export — format for Obsidian wiki page
# ---------------------------------------------------------------------------
tracker_export() {
    _tracker_require_jq

    local filter_args=()
    local title="Technique Success Rates"

    while [ $# -gt 0 ]; do
        case "$1" in
            --title)    title="$2"; shift 2 ;;
            *)          filter_args+=("$1"); shift ;;
        esac
    done

    local records
    records=$(tracker_query "${filter_args[@]+"${filter_args[@]}"}")

    if [ -z "$records" ]; then
        echo "# $title"
        echo ""
        echo "No technique execution records found."
        return 0
    fi

    local report_json
    report_json=$(echo "$records" | jq -s '
        group_by(.technique_id) | map({
            technique_id: .[0].technique_id,
            technique_name: .[0].technique_name,
            attempts: length,
            successes: [.[] | select(.outcome == "success")] | length,
            partials: [.[] | select(.outcome == "partial")] | length,
            failures: [.[] | select(.outcome == "fail")] | length,
            blocked: [.[] | select(.outcome == "blocked")] | length,
            success_rate: (
                (
                    ([.[] | select(.outcome == "success")] | length) +
                    (([.[] | select(.outcome == "partial")] | length) * 0.5)
                ) / length * 100 | round
            ),
            avg_time_seconds: (
                [.[] | .time_to_complete_seconds] | add / length | round
            ),
            detection_rate: (
                ([.[] | select(.detection_observed == true)] | length) / length * 100 | round
            ),
            last_used: (sort_by(.timestamp) | last | .timestamp)
        }) | sort_by(-.success_rate)')

    local total_attempts overall_rate
    total_attempts=$(echo "$report_json" | jq '[.[].attempts] | add')
    overall_rate=$(echo "$report_json" | jq '
        ([.[].successes] | add) as $s |
        ([.[].partials] | add) as $p |
        ([.[].attempts] | add) as $a |
        (($s + ($p * 0.5)) / $a * 100 | round)')

    local generated
    generated="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

    cat <<EOF
# $title

> Generated: $generated
> Total attempts: $total_attempts | Overall success rate: ${overall_rate}%

## Summary

| Technique | Name | Attempts | Success | Partial | Fail | Blocked | Rate | Avg Time | Detection |
|-----------|------|----------|---------|---------|------|---------|------|----------|-----------|
EOF

    echo "$report_json" | jq -r '.[] |
        "| " + .technique_id +
        " | " + .technique_name +
        " | " + (.attempts | tostring) +
        " | " + (.successes | tostring) +
        " | " + (.partials | tostring) +
        " | " + (.failures | tostring) +
        " | " + (.blocked | tostring) +
        " | " + (.success_rate | tostring) + "%" +
        " | " + (.avg_time_seconds | tostring) + "s" +
        " | " + (.detection_rate | tostring) + "%" +
        " |"'

    echo ""
    echo "## Per-Technique Detail"
    echo ""

    echo "$report_json" | jq -r '
        .[] | "### " + .technique_id + " — " + .technique_name + "\n" +
        "- **Success rate:** " + (.success_rate | tostring) + "%\n" +
        "- **Attempts:** " + (.attempts | tostring) +
            " (success: " + (.successes | tostring) +
            ", partial: " + (.partials | tostring) +
            ", fail: " + (.failures | tostring) +
            ", blocked: " + (.blocked | tostring) + ")\n" +
        "- **Avg completion time:** " + (.avg_time_seconds | tostring) + "s\n" +
        "- **Detection rate:** " + (.detection_rate | tostring) + "%\n" +
        "- **Last used:** " + .last_used + "\n"'
}

# ---------------------------------------------------------------------------
# CLI interface
# ---------------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-help}" in
        log)
            shift
            tracker_log "$@"
            ;;
        query)
            shift
            tracker_query "$@"
            ;;
        report)
            shift
            tracker_report "$@"
            ;;
        export)
            shift
            tracker_export "$@"
            ;;
        help|*)
            echo "Usage: technique-tracker.sh <command> [options...]"
            echo ""
            echo "Commands:"
            echo "  log      Append a technique execution record"
            echo "  query    Filter records from store"
            echo "  report   Summary table of technique success rates"
            echo "  export   Format report as Obsidian wiki page"
            echo ""
            echo "Log options:"
            echo "  --technique-id ID      MITRE ATT&CK ID (T####[.###])"
            echo "  --technique-name NAME  Human-readable name"
            echo "  --target-host HOST     Target hostname"
            echo "  --target-os OS         windows|linux|macos|network|unknown"
            echo "  --outcome RESULT       success|fail|partial|blocked"
            echo "  --timestamp ISO8601    Execution timestamp (default: now)"
            echo "  --engagement-id ID     Engagement identifier"
            echo "  --context TEXT         Free-text notes"
            echo "  --detection            Detection was observed"
            echo "  --time SECONDS         Wall-clock seconds to complete"
            echo "  --opsec-score SCORE    OPSEC stealth score (0-100, from opsec-scorer.sh)"
            echo ""
            echo "Query/Report/Export filter options:"
            echo "  --technique-id ID      Filter by technique"
            echo "  --target-os OS         Filter by OS"
            echo "  --outcome RESULT       Filter by outcome"
            echo "  --target-host HOST     Filter by host"
            echo "  --engagement-id ID     Filter by engagement"
            echo "  --date-from ISO8601    Records on or after date"
            echo "  --date-to ISO8601      Records on or before date"
            echo ""
            echo "Report options:"
            echo "  --json                 Output as JSON instead of table"
            echo ""
            echo "Export options:"
            echo "  --title TEXT           Wiki page title"
            echo ""
            echo "Environment:"
            echo "  TRACKER_DATA_DIR       Data directory (default: data/technique-outcomes/)"
            echo "  TRACKER_STORE          JSONL file path (default: \$TRACKER_DATA_DIR/outcomes.jsonl)"
            ;;
    esac
fi
