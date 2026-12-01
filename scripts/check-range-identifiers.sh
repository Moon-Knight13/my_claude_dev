#!/usr/bin/env bash
# check-range-identifiers.sh — pre-commit hook to block range-specific
# identifiers from being committed to public repos.
#
# Patterns checked:
#   - Real range subnets (configurable via .range-identifiers.conf)
#   - DCM as standalone identifier
#   - Range-specific names (t10, cr14, etc.)
#
# Allowlist: .range-identifiers-allowlist.txt (one pattern per line)
# Config: .range-identifiers.conf (blocked subnet patterns)
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
CONF="$REPO_ROOT/.range-identifiers.conf"
ALLOWLIST="$REPO_ROOT/.range-identifiers-allowlist.txt"

# Default blocked patterns — override with .range-identifiers.conf
BLOCKED_SUBNETS=(
    '10\.181\.[0-9]+'
    '10\.182\.[0-9]+'
    '10\.183\.[0-9]+'
    '10\.10\.14\.[0-9]+'
)
BLOCKED_WORDS=(
    '\bDCM\b'
    '\bcr14\b'
    '\bt10[- ]range\b'
    '\bt10[- ]current\b'
)

# Load custom patterns if config exists
if [[ -f "$CONF" ]]; then
    while IFS= read -r line; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        BLOCKED_SUBNETS+=("$line")
    done < "$CONF"
fi

# Build combined regex
all_patterns=()
for p in "${BLOCKED_SUBNETS[@]}"; do
    all_patterns+=("$p")
done
for p in "${BLOCKED_WORDS[@]}"; do
    all_patterns+=("$p")
done

COMBINED="$(IFS='|'; echo "${all_patterns[*]}")"

# Load allowlist
ALLOWLIST_PATTERNS=()
if [[ -f "$ALLOWLIST" ]]; then
    while IFS= read -r line; do
        [[ -z "$line" || "$line" == \#* ]] && continue
        ALLOWLIST_PATTERNS+=("$line")
    done < "$ALLOWLIST"
fi

is_allowlisted() {
    local file="$1"
    for pattern in "${ALLOWLIST_PATTERNS[@]}"; do
        # shellcheck disable=SC2053
        if [[ "$file" == $pattern ]]; then
            return 0
        fi
    done
    return 1
}

VIOLATIONS=0
VIOLATION_DETAILS=""

# Check staged files only
while IFS= read -r file; do
    [[ -z "$file" ]] && continue

    # Skip binary files
    if file --brief --mime-type "$file" 2>/dev/null | grep -qv '^text/'; then
        continue
    fi

    # Skip allowlisted files
    if is_allowlisted "$file"; then
        continue
    fi

    # Skip this script itself and its config
    base="$(basename "$file")"
    if [[ "$base" == "check-range-identifiers.sh" || "$base" == ".range-identifiers.conf" || "$base" == ".range-identifiers-allowlist.txt" ]]; then
        continue
    fi

    matches="$(grep -nE "$COMBINED" "$file" 2>/dev/null || true)"
    if [[ -n "$matches" ]]; then
        while IFS= read -r match; do
            VIOLATIONS=$((VIOLATIONS + 1))
            VIOLATION_DETAILS="${VIOLATION_DETAILS}  ${file}:${match}\n"
        done <<< "$matches"
    fi
done < <(git diff --cached --name-only --diff-filter=ACM)

if [[ "$VIOLATIONS" -gt 0 ]]; then
    echo "ERROR: Range-specific identifiers found in staged files ($VIOLATIONS violations)"
    echo ""
    echo "These patterns expose real range infrastructure in a public repo:"
    printf '%b' "$VIOLATION_DETAILS"
    echo ""
    echo "Replace with generic IPs (10.0.100.x) and generic names."
    echo "If intentional, add file to .range-identifiers-allowlist.txt"
    exit 1
fi
