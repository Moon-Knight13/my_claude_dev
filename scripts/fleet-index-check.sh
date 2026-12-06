#!/usr/bin/env bash
# Fleet index freshness check.
# Compares GitHub repos against project-routes.yaml entries.
# Reports unrouted repos. Can be run as scheduled task or pre-commit.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SKIP_REPOS="Moon-Knight13 .github"

# Locate project-routes.yaml — harness/ preferred, .claude/modes/ fallback
ROUTES_FILE=""
for candidate in "$REPO_ROOT/harness/modes/project-routes.yaml" \
                 "$REPO_ROOT/.claude/modes/project-routes.yaml"; do
    if [[ -f "$candidate" ]]; then
        ROUTES_FILE="$candidate"
        break
    fi
done

if [[ -z "$ROUTES_FILE" ]]; then
    echo "ERROR: project-routes.yaml not found" >&2
    exit 2
fi

if ! command -v gh &>/dev/null; then
    echo "ERROR: gh CLI not found" >&2
    exit 2
fi

# Fetch current GitHub repos (non-archived)
mapfile -t github_repos < <(
    gh repo list Moon-Knight13 --no-archived --json name --jq '.[].name' \
        | sort
)

if [[ ${#github_repos[@]} -eq 0 ]]; then
    echo "ERROR: gh returned no repos — check auth" >&2
    exit 2
fi

# Extract routed repo names from routes section (lowercase match)
mapfile -t routed_names < <(
    grep -oP '"github\.com/moon-knight13/\K[^"]+' "$ROUTES_FILE" \
        | sort -u
)

total=${#github_repos[@]}
gaps=()

for repo in "${github_repos[@]}"; do
    # Skip profile and meta repos
    skip=false
    for s in $SKIP_REPOS; do
        if [[ "$repo" == "$s" ]]; then
            skip=true
            break
        fi
    done
    $skip && continue

    # Case-insensitive match against routed names
    found=false
    repo_lower="${repo,,}"
    for routed in "${routed_names[@]}"; do
        if [[ "${routed,,}" == "$repo_lower" ]]; then
            found=true
            break
        fi
    done

    if ! $found; then
        gaps+=("$repo")
    fi
done

routed_count=$((total - ${#gaps[@]}))

if [[ ${#gaps[@]} -eq 0 ]]; then
    echo "Fleet index check: $total repos, $routed_count routed, 0 gaps"
    exit 0
else
    echo "Fleet index check: $total repos, $routed_count routed, ${#gaps[@]} gaps"
    for g in "${gaps[@]}"; do
        echo "  UNROUTED: $g (suggest: dev)"
    done
    exit 1
fi
