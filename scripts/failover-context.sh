#!/usr/bin/env bash
# failover-context.sh — Multi-source context reconstruction for failover/handover.
#
# Generates a structured markdown briefing from durable stores.
# Eliminates manual state reconstruction on failover OR session handover.
#
# Sources (graceful degradation — works with any subset):
#   1. Git state (commits, branches, PRs, issues)
#   2. Thread dispatch ledger (in-flight T3 threads)
#   3. Active mode
#   4. Obsidian engagement state (if engagement active)
#   5. Spoke connectivity
#
# Usage:
#   failover-context.sh                    # full briefing to stdout
#   failover-context.sh --output FILE      # write to file
#   failover-context.sh --compact          # under 4000 tokens for small-context models
#   failover-context.sh --section STATE    # only engagement state section
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LEDGER_SCRIPT="$PROJECT_DIR/scripts/thread-ledger.sh"
LOAD_ENV="$PROJECT_DIR/scripts/lib/load-env.sh"
MODE_FILE="$PROJECT_DIR/.claude/.active-mode"

OUTPUT=""
COMPACT=false
SECTION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output)  OUTPUT="$2"; shift 2 ;;
        --compact) COMPACT=true; shift ;;
        --section) SECTION="$2"; shift 2 ;;
        -h|--help)
            echo "Usage: failover-context.sh [--output FILE] [--compact] [--section NAME]"
            echo "Sections: state, threads, git, issues, spokes"
            exit 0
            ;;
        *) echo "Unknown flag: $1" >&2; exit 1 ;;
    esac
done

# Load env if available (for Tuoni/range credentials)
if [[ -f "$LOAD_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$LOAD_ENV" 2>/dev/null || true
fi

emit() {
    if [[ -n "$OUTPUT" ]]; then
        printf '%s\n' "$1" >> "$OUTPUT"
    else
        printf '%s\n' "$1"
    fi
}

# Initialize output file
if [[ -n "$OUTPUT" ]]; then
    : > "$OUTPUT"
fi

# ── Header ──
section_header() {
    local mode
    mode="$(cat "$MODE_FILE" 2>/dev/null || echo "unknown")"
    emit "# Context Briefing"
    emit "Generated: $(date -u '+%Y-%m-%d %H:%M UTC')"
    emit "Mode: $mode"
    emit "Project: $(basename "$PROJECT_DIR")"
    emit ""
}

# ── Engagement State (from Obsidian) ──
section_state() {
    emit "## Engagement State"

    # Check for engagement gate files
    local eng_dir="$PROJECT_DIR/engagements"
    if [[ -d "$eng_dir" ]]; then
        local eng_files
        eng_files=$(find "$eng_dir" -name '*.yaml' -o -name '*.yml' 2>/dev/null | head -5)
        if [[ -n "$eng_files" ]]; then
            emit "Active engagement gates:"
            while IFS= read -r f; do
                emit "- $(basename "$f")"
                # Extract key fields from YAML
                grep -E '^(id|mode|name|wiki_page):' "$f" 2>/dev/null | sed 's/^/  /' | while IFS= read -r line; do
                    emit "$line"
                done
            done <<< "$eng_files"
        else
            emit "No active engagement."
        fi
    else
        emit "No engagement directory."
    fi
    emit ""
}

# ── Thread Ledger ──
section_threads() {
    emit "## In-Flight Work (Thread Ledger)"

    if [[ -x "$LEDGER_SCRIPT" ]]; then
        local brief
        brief="$("$LEDGER_SCRIPT" brief 2>/dev/null || echo "Ledger unavailable.")"
        # Strip the header since we already have one
        printf '%s\n' "$brief" | grep -v '^## In-Flight' | while IFS= read -r line; do
            emit "$line"
        done
    else
        emit "Thread ledger not available."
    fi
    emit ""
}

# ── Git State ──
section_git() {
    emit "## Git State"

    local branch
    branch="$(git -C "$PROJECT_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")"
    emit "Branch: $branch"

    # Uncommitted changes
    local status
    status="$(git -C "$PROJECT_DIR" status --porcelain 2>/dev/null | wc -l)"
    if [[ "$status" -gt 0 ]]; then
        emit "Uncommitted changes: $status files"
    else
        emit "Working tree: clean"
    fi

    # Recent commits
    emit ""
    emit "### Recent Commits (last 10)"
    emit '```'
    git -C "$PROJECT_DIR" log --oneline -10 2>/dev/null || echo "git log unavailable"
    emit '```'

    # Stashed changes
    local stash_count
    stash_count="$(git -C "$PROJECT_DIR" stash list 2>/dev/null | wc -l)"
    if [[ "$stash_count" -gt 0 ]]; then
        emit "Stashed changes: $stash_count"
    fi

    emit ""
}

# ── Open Issues/PRs ──
section_issues() {
    emit "## Open Issues & PRs"

    # Open PRs across fleet
    if command -v gh &>/dev/null; then
        emit "### Open PRs"
        local prs
        prs="$(gh search prs --owner=Moon-Knight13 --state=open --limit=20 --json repository,number,title 2>/dev/null \
            | python3 -I -c '
import json, sys
try:
    data = json.load(sys.stdin)
    if not data:
        print("None")
    else:
        for pr in data:
            repo = pr.get("repository", {}).get("nameWithOwner", "?")
            num = pr.get("number", "?")
            title = pr.get("title", "?")[:60]
            print("- %s #%s: %s" % (repo, num, title))
except Exception:
    print("gh query failed")
' 2>/dev/null || echo "gh unavailable")"
        emit "$prs"
        emit ""

        if [[ "$COMPACT" == "false" ]]; then
            emit "### Priority Issues (my_claude_dev)"
            local issues
            issues="$(gh issue list --repo Moon-Knight13/my_claude_dev --state open --limit 10 \
                --json number,title,labels \
                --jq '.[] | "#\(.number) \(.title) [\(.labels | map(.name) | join(","))]"' 2>/dev/null \
                | head -10 || echo "gh unavailable")"
            emit "$issues"
        fi
    else
        emit "gh CLI not available."
    fi

    emit ""
}

# ── Spoke Connectivity ──
section_spokes() {
    emit "## Spoke Connectivity"

    local spokes=("deploybox" "kali")
    for spoke in "${spokes[@]}"; do
        if ssh -o ConnectTimeout=3 -o BatchMode=yes "$spoke" echo ok &>/dev/null; then
            emit "- $spoke: **REACHABLE**"
        else
            emit "- $spoke: UNREACHABLE"
        fi
    done

    # Tuoni check (non-blocking)
    local tuoni_host="${TUONI_HOST:-}"
    if [[ -n "$tuoni_host" ]]; then
        if curl -sk --connect-timeout 3 "https://${tuoni_host}:8443/api/v1/status" &>/dev/null; then
            emit "- Tuoni ($tuoni_host): **REACHABLE**"
        else
            emit "- Tuoni ($tuoni_host): UNREACHABLE"
        fi
    else
        emit "- Tuoni: not configured (TUONI_HOST unset)"
    fi

    emit ""
}

# ── Suggested Next Actions ──
section_actions() {
    emit "## Suggested Next Actions"
    emit ""

    # Derive from mode and state
    local mode
    mode="$(cat "$MODE_FILE" 2>/dev/null || echo "unknown")"

    case "$mode" in
        red-team|purple)
            emit "1. Check Obsidian engagement page for current phase and targets"
            emit "2. Review thread ledger for incomplete operations"
            emit "3. Verify C2 agent connectivity via tuoni-mcp"
            emit "4. Resume from last documented finding in wiki"
            ;;
        red-dev)
            emit "1. Check thread ledger for incomplete exploit dev work"
            emit "2. Review recent commits for work in progress"
            emit "3. Check open issues for next priority"
            ;;
        platform-ops)
            emit "1. Check morning report for fleet status"
            emit "2. Review open PRs for merge candidates"
            emit "3. Check issue board for ready stories"
            emit "4. Run spoke health check if connectivity needed"
            ;;
        green-dev)
            emit "1. Check Providentia for range infrastructure state"
            emit "2. Review deployment pipeline status"
            emit "3. Check thread ledger for in-progress deploys"
            ;;
        *)
            emit "1. Review thread ledger for in-flight work"
            emit "2. Check open issues and PRs"
            emit "3. Verify spoke connectivity if needed"
            ;;
    esac

    emit ""
}

# ── Run sections ──
if [[ -n "$SECTION" ]]; then
    section_header
    case "$SECTION" in
        state)   section_state ;;
        threads) section_threads ;;
        git)     section_git ;;
        issues)  section_issues ;;
        spokes)  section_spokes ;;
        actions) section_actions ;;
        *) echo "Unknown section: $SECTION" >&2; exit 1 ;;
    esac
else
    section_header
    section_state
    section_threads
    section_git
    if [[ "$COMPACT" == "false" ]]; then
        section_issues
        section_spokes
    fi
    section_actions
fi
