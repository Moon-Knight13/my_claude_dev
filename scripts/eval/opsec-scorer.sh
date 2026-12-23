#!/usr/bin/env bash
# opsec-scorer.sh — OPSEC stealth scoring for ATT&CK techniques.
# Scores techniques 0-100 (100 = most stealthy) based on artifact profiles.
# Catalog stored as committed JSON in data/opsec-scores/catalog.json.

set -euo pipefail

REPO_ROOT="${OPSEC_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
CATALOG_PATH="${OPSEC_CATALOG:-$REPO_ROOT/data/opsec-scores/catalog.json}"
CATALOG_LOCK="${OPSEC_CATALOG_LOCK:-$REPO_ROOT/data/opsec-scores/.catalog.lock}"

readonly VALID_ARTIFACT_TYPES="child_process network_connection file_write registry_write event_log memory_artifact"
readonly VALID_DETECTION_LEVELS="low medium high critical"
readonly TECHNIQUE_ID_REGEX='^T[0-9]{4}(\.[0-9]{3})?$'

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_die() {
    echo "ERROR: $*" >&2
    return 1
}

_require_jq() {
    command -v jq &>/dev/null || _die "jq required"
}

_require_catalog() {
    [ -f "$CATALOG_PATH" ] || _die "catalog not found: $CATALOG_PATH"
}

_validate_technique_id() {
    local tid="$1"
    [[ "$tid" =~ $TECHNIQUE_ID_REGEX ]] || _die "invalid technique_id '$tid' (expected T####[.###])"
}

_validate_artifact_type() {
    local atype="$1"
    local valid
    for valid in $VALID_ARTIFACT_TYPES; do
        [ "$valid" = "$atype" ] && return 0
    done
    _die "invalid artifact type '$atype' (valid: $VALID_ARTIFACT_TYPES)"
}

_validate_detection_level() {
    local level="$1"
    local valid
    for valid in $VALID_DETECTION_LEVELS; do
        [ "$valid" = "$level" ] && return 0
    done
    _die "invalid detection_likelihood '$level' (valid: $VALID_DETECTION_LEVELS)"
}

_validate_weight() {
    local w="$1"
    if ! [[ "$w" =~ ^[0-9]+$ ]] || [ "$w" -lt 0 ] || [ "$w" -gt 10 ]; then
        _die "weight must be integer 0-10, got '$w'"
    fi
}

_write_catalog_locked() {
    local new_content="$1"
    mkdir -p "$(dirname "$CATALOG_LOCK")"
    (
        flock -w 5 200 || _die "could not acquire catalog lock"
        echo "$new_content" > "$CATALOG_PATH"
    ) 200>"$CATALOG_LOCK"
}

_modify_catalog_locked() {
    local jq_filter="$1"
    shift
    mkdir -p "$(dirname "$CATALOG_LOCK")"
    (
        flock -w 5 200 || _die "could not acquire catalog lock"
        local result
        result=$(jq "$jq_filter" "$@" "$CATALOG_PATH")
        echo "$result" > "$CATALOG_PATH"
    ) 200>"$CATALOG_LOCK"
}

# ---------------------------------------------------------------------------
# score — compute stealth score for a technique
# ---------------------------------------------------------------------------
opsec_score() {
    _require_jq
    _require_catalog

    local technique_id=""
    local format="text"

    while [ $# -gt 0 ]; do
        case "$1" in
            --technique-id) technique_id="$2"; shift 2 ;;
            --json)         format="json"; shift ;;
            *)              _die "unknown score option: $1" ;;
        esac
    done

    [ -z "$technique_id" ] && _die "required: --technique-id"
    _validate_technique_id "$technique_id"

    local technique
    technique=$(jq -e --arg tid "$technique_id" '.techniques[] | select(.technique_id == $tid)' "$CATALOG_PATH" 2>/dev/null) \
        || _die "technique '$technique_id' not found in catalog"

    local max_penalty
    max_penalty=$(jq -r '.max_penalty' "$CATALOG_PATH")

    local result
    result=$(echo "$technique" | jq --argjson mp "$max_penalty" --slurpfile cat "$CATALOG_PATH" '
        ($cat[0].detection_multipliers) as $mult |
        [.artifacts[] |
            .weight * (
                if .detection_likelihood == "low" then $mult.low
                elif .detection_likelihood == "medium" then $mult.medium
                elif .detection_likelihood == "high" then $mult.high
                elif .detection_likelihood == "critical" then $mult.critical
                else 1 end
            )
        ] | add // 0 |
        . as $penalty |
        {
            technique_id: $tid,
            technique_name: ($cat[0].techniques[] | select(.technique_id == $tid) | .technique_name),
            penalty: $penalty,
            max_penalty: $mp,
            score: ([0, (100 - ($penalty / $mp * 100) | round)] | max),
            artifact_count: ($cat[0].techniques[] | select(.technique_id == $tid) | .artifacts | length),
            artifacts: ($cat[0].techniques[] | select(.technique_id == $tid) | .artifacts)
        }' --arg tid "$technique_id")

    if [ "$format" = "json" ]; then
        echo "$result"
    else
        local score name penalty artifact_count
        score=$(echo "$result" | jq -r '.score')
        name=$(echo "$result" | jq -r '.technique_name')
        penalty=$(echo "$result" | jq -r '.penalty')
        artifact_count=$(echo "$result" | jq -r '.artifact_count')

        local grade
        if [ "$score" -ge 90 ]; then grade="EXCELLENT"
        elif [ "$score" -ge 70 ]; then grade="GOOD"
        elif [ "$score" -ge 50 ]; then grade="MODERATE"
        elif [ "$score" -ge 30 ]; then grade="RISKY"
        else grade="DANGEROUS"
        fi

        echo "$technique_id  $name"
        echo "  Score: $score/100 ($grade)"
        echo "  Penalty: $penalty/$max_penalty"
        echo "  Artifacts: $artifact_count"
        echo ""
        echo "$result" | jq -r '.artifacts[] | "  - " + .type + " (w:" + (.weight | tostring) + " d:" + .detection_likelihood + ") " + (.description // "")'
    fi
}

# ---------------------------------------------------------------------------
# catalog — list all cataloged techniques
# ---------------------------------------------------------------------------
opsec_catalog() {
    _require_jq
    _require_catalog

    local format="table"
    local filter_platform=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --json)       format="json"; shift ;;
            --platform)   filter_platform="$2"; shift 2 ;;
            *)            _die "unknown catalog option: $1" ;;
        esac
    done

    local techniques
    if [ -n "$filter_platform" ]; then
        techniques=$(jq --arg p "$filter_platform" '[.techniques[] | select(.platforms != null and (.platforms[] | . == $p))]' "$CATALOG_PATH")
    else
        techniques=$(jq '.techniques' "$CATALOG_PATH")
    fi

    local count
    count=$(echo "$techniques" | jq 'length')

    if [ "$format" = "json" ]; then
        echo "$techniques"
        return 0
    fi

    echo "OPSEC Artifact Catalog ($count techniques)"
    echo ""
    printf "%-14s %-40s %10s %10s\n" "TECHNIQUE" "NAME" "ARTIFACTS" "PLATFORMS"
    printf "%s\n" "$(printf '%.0s-' {1..78})"

    echo "$techniques" | jq -r '.[] | [
        .technique_id,
        (.technique_name | if length > 40 then .[:37] + "..." else . end),
        (.artifacts | length | tostring),
        ((.platforms // []) | join(","))
    ] | @tsv' | while IFS=$'\t' read -r tid name acount plats; do
        printf "%-14s %-40s %10s %10s\n" "$tid" "$name" "$acount" "$plats"
    done
}

# ---------------------------------------------------------------------------
# report — ranked stealth scores
# ---------------------------------------------------------------------------
opsec_report() {
    _require_jq
    _require_catalog

    local format="table"
    local filter_platform=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --json)       format="json"; shift ;;
            --platform)   filter_platform="$2"; shift 2 ;;
            *)            _die "unknown report option: $1" ;;
        esac
    done

    local report
    report=$(jq --arg plat "$filter_platform" '
        .detection_multipliers as $mult |
        .max_penalty as $mp |
        [.techniques[]
            | select($plat == "" or (.platforms != null and (.platforms[] | . == $plat)))
            | . as $t |
            {
                technique_id: .technique_id,
                technique_name: .technique_name,
                platforms: (.platforms // []),
                artifact_count: (.artifacts | length),
                penalty: ([.artifacts[] |
                    .weight * (
                        if .detection_likelihood == "low" then $mult.low
                        elif .detection_likelihood == "medium" then $mult.medium
                        elif .detection_likelihood == "high" then $mult.high
                        elif .detection_likelihood == "critical" then $mult.critical
                        else 1 end
                    )
                ] | add // 0),
                score: ([0, (100 - (([.artifacts[] |
                    .weight * (
                        if .detection_likelihood == "low" then $mult.low
                        elif .detection_likelihood == "medium" then $mult.medium
                        elif .detection_likelihood == "high" then $mult.high
                        elif .detection_likelihood == "critical" then $mult.critical
                        else 1 end
                    )
                ] | add // 0) / $mp * 100) | round)] | max)
            }
        ] | sort_by(-.score)' "$CATALOG_PATH")

    if [ "$format" = "json" ]; then
        echo "$report"
        return 0
    fi

    local count
    count=$(echo "$report" | jq 'length')

    if [ "$count" = "0" ]; then
        echo "No techniques in catalog."
        return 0
    fi

    echo "OPSEC Stealth Report ($count techniques, ranked by score)"
    echo ""
    printf "%-14s %-35s %6s %8s %10s %8s\n" \
        "TECHNIQUE" "NAME" "SCORE" "GRADE" "ARTIFACTS" "PENALTY"
    printf "%s\n" "$(printf '%.0s-' {1..85})"

    echo "$report" | jq -r '.[] | [
        .technique_id,
        (.technique_name | if length > 35 then .[:32] + "..." else . end),
        .score,
        (if .score >= 90 then "EXCEL"
         elif .score >= 70 then "GOOD"
         elif .score >= 50 then "MOD"
         elif .score >= 30 then "RISKY"
         else "DANGER" end),
        .artifact_count,
        .penalty
    ] | @tsv' | while IFS=$'\t' read -r tid name score grade acount penalty; do
        printf "%-14s %-35s %6s %8s %10s %8s\n" \
            "$tid" "$name" "$score" "$grade" "$acount" "$penalty"
    done
}

# ---------------------------------------------------------------------------
# add — add or update technique artifact profile
# ---------------------------------------------------------------------------
opsec_add() {
    _require_jq
    _require_catalog

    local technique_id="" technique_name="" platform="" notes=""
    local -a artifact_specs=()

    while [ $# -gt 0 ]; do
        case "$1" in
            --technique-id)   technique_id="$2"; shift 2 ;;
            --technique-name) technique_name="$2"; shift 2 ;;
            --platform)       platform="$2"; shift 2 ;;
            --notes)          notes="$2"; shift 2 ;;
            --artifact)       artifact_specs+=("$2"); shift 2 ;;
            *)                _die "unknown add option: $1" ;;
        esac
    done

    [ -z "$technique_id" ] && _die "required: --technique-id"
    [ -z "$technique_name" ] && _die "required: --technique-name"
    _validate_technique_id "$technique_id"

    local artifacts_json="[]"
    for spec in "${artifact_specs[@]+"${artifact_specs[@]}"}"; do
        local atype aweight alevel adesc
        IFS=':' read -r atype aweight alevel adesc <<< "$spec"
        _validate_artifact_type "$atype"
        _validate_weight "$aweight"
        _validate_detection_level "$alevel"
        artifacts_json=$(echo "$artifacts_json" | jq \
            --arg t "$atype" \
            --argjson w "$aweight" \
            --arg d "$alevel" \
            --arg desc "${adesc:-}" \
            '. + [{type: $t, weight: $w, detection_likelihood: $d} | if $desc != "" then . + {description: $desc} else . end]')
    done

    local platforms_json="[]"
    if [ -n "$platform" ]; then
        IFS=',' read -ra plats <<< "$platform"
        for p in "${plats[@]}"; do
            platforms_json=$(echo "$platforms_json" | jq --arg p "$p" '. + [$p]')
        done
    fi

    local new_entry
    new_entry=$(jq -n \
        --arg tid "$technique_id" \
        --arg tname "$technique_name" \
        --argjson platforms "$platforms_json" \
        --argjson artifacts "$artifacts_json" \
        --arg notes "$notes" \
        '{
            technique_id: $tid,
            technique_name: $tname,
            platforms: $platforms,
            artifacts: $artifacts
        } | if $notes != "" then . + {notes: $notes} else . end')

    local action_file
    action_file=$(mktemp)
    mkdir -p "$(dirname "$CATALOG_LOCK")"
    (
        flock -w 5 200 || _die "could not acquire catalog lock"
        local existing
        existing=$(jq --arg tid "$technique_id" \
            '[.techniques[] | select(.technique_id == $tid)] | length' "$CATALOG_PATH")

        local updated_catalog
        if [ "$existing" -gt 0 ]; then
            updated_catalog=$(jq --arg tid "$technique_id" --argjson entry "$new_entry" \
                '.techniques = [.techniques[] | if .technique_id == $tid then $entry else . end]' "$CATALOG_PATH")
            echo "$updated_catalog" > "$CATALOG_PATH"
            echo "Updated" > "$action_file"
        else
            updated_catalog=$(jq --argjson entry "$new_entry" \
                '.techniques += [$entry]' "$CATALOG_PATH")
            echo "$updated_catalog" > "$CATALOG_PATH"
            echo "Added" > "$action_file"
        fi
    ) 200>"$CATALOG_LOCK"

    local action
    action=$(cat "$action_file")
    rm -f "$action_file"

    echo "$action: $technique_id ($technique_name)"

    echo "$new_entry"
}

# ---------------------------------------------------------------------------
# remove — remove technique from catalog
# ---------------------------------------------------------------------------
opsec_remove() {
    _require_jq
    _require_catalog

    local technique_id=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --technique-id) technique_id="$2"; shift 2 ;;
            *)              _die "unknown remove option: $1" ;;
        esac
    done

    [ -z "$technique_id" ] && _die "required: --technique-id"
    _validate_technique_id "$technique_id"

    mkdir -p "$(dirname "$CATALOG_LOCK")"
    (
        flock -w 5 200 || _die "could not acquire catalog lock"
        local existing
        existing=$(jq --arg tid "$technique_id" \
            '[.techniques[] | select(.technique_id == $tid)] | length' "$CATALOG_PATH")
        [ "$existing" = "0" ] && _die "technique '$technique_id' not found in catalog"

        local updated_catalog
        updated_catalog=$(jq --arg tid "$technique_id" \
            '.techniques = [.techniques[] | select(.technique_id != $tid)]' "$CATALOG_PATH")
        echo "$updated_catalog" > "$CATALOG_PATH"
    ) 200>"$CATALOG_LOCK"
    echo "Removed: $technique_id"
}

# ---------------------------------------------------------------------------
# CLI interface
# ---------------------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-help}" in
        score)
            shift
            opsec_score "$@"
            ;;
        catalog)
            shift
            opsec_catalog "$@"
            ;;
        report)
            shift
            opsec_report "$@"
            ;;
        add)
            shift
            opsec_add "$@"
            ;;
        remove)
            shift
            opsec_remove "$@"
            ;;
        help|*)
            echo "Usage: opsec-scorer.sh <command> [options...]"
            echo ""
            echo "Commands:"
            echo "  score      Score a technique by its artifact profile"
            echo "  catalog    List all cataloged technique artifact profiles"
            echo "  report     Ranked stealth score table"
            echo "  add        Add or update a technique artifact profile"
            echo "  remove     Remove a technique from the catalog"
            echo ""
            echo "Score options:"
            echo "  --technique-id ID       MITRE ATT&CK ID (T####[.###])"
            echo "  --json                  Output as JSON"
            echo ""
            echo "Catalog options:"
            echo "  --json                  Output as JSON"
            echo "  --platform PLATFORM     Filter by platform (windows|linux|macos|network)"
            echo ""
            echo "Report options:"
            echo "  --json                  Output as JSON"
            echo "  --platform PLATFORM     Filter by platform"
            echo ""
            echo "Add options:"
            echo "  --technique-id ID       MITRE ATT&CK ID (required)"
            echo "  --technique-name NAME   Human-readable name (required)"
            echo "  --platform PLATFORMS    Comma-separated platforms"
            echo "  --notes TEXT            OPSEC notes"
            echo "  --artifact SPEC         Artifact as type:weight:likelihood[:description]"
            echo "                          (repeatable)"
            echo ""
            echo "Remove options:"
            echo "  --technique-id ID       MITRE ATT&CK ID (required)"
            echo ""
            echo "Environment:"
            echo "  OPSEC_CATALOG           Catalog JSON path (default: data/opsec-scores/catalog.json)"
            echo ""
            echo "Score grading:"
            echo "  90-100  EXCELLENT  Minimal observable artifacts"
            echo "  70-89   GOOD      Low detection risk"
            echo "  50-69   MODERATE  Some detection risk"
            echo "  30-49   RISKY     Likely detected by modern EDR"
            echo "  0-29    DANGEROUS Auto-blocked by autonomous EDR"
            ;;
    esac
fi
