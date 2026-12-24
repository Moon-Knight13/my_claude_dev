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

# Mode: precommit (default) checks staged files, ci scans a directory tree
# and outputs redacted results (file:line + pattern class, never matched content).
MODE="precommit"
SCAN_DIR=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --ci)       MODE="ci"; shift ;;
        --scan-dir) SCAN_DIR="$2"; shift 2 ;;
        -h|--help)
            echo "Usage: $0 [--ci [--scan-dir <dir>]]"
            echo "  (default)  pre-commit hook: check staged files"
            echo "  --ci       CI/report mode: scan tracked files, redacted output"
            echo "  --scan-dir scan arbitrary directory instead of git repo"
            exit 0 ;;
        *) echo "Unknown flag: $1" >&2; exit 2 ;;
    esac
done

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || echo "${SCAN_DIR:-.}")"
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
    # Strip repo root prefix so allowlist can use relative paths
    local relpath="${file#"$REPO_ROOT"/}"
    for pattern in "${ALLOWLIST_PATTERNS[@]}"; do
        # shellcheck disable=SC2053
        if [[ "$relpath" == $pattern ]]; then
            return 0
        fi
    done
    return 1
}

classify_match() {
    local line="$1"
    for p in "${BLOCKED_SUBNETS[@]}"; do
        if echo "$line" | grep -qE "$p"; then
            echo "RANGE-SUBNET"
            return
        fi
    done
    echo "RANGE-KEYWORD"
}

scan_file() {
    local file="$1"

    # Skip binary files
    if file --brief --mime-type "$file" 2>/dev/null | grep -qv '^text/'; then
        return
    fi

    # Skip allowlisted files
    if is_allowlisted "$file"; then
        return
    fi

    # Skip this script itself and its config
    local base
    base="$(basename "$file")"
    if [[ "$base" == "check-range-identifiers.sh" || "$base" == ".range-identifiers.conf" || "$base" == ".range-identifiers-allowlist.txt" ]]; then
        return
    fi

    grep -nE "$COMBINED" "$file" 2>/dev/null || true
}

VIOLATIONS=0
VIOLATION_FILES=0
VIOLATION_DETAILS=""

if [[ "$MODE" == "ci" ]]; then
    # CI mode: scan all text files, output REDACTED (no matched content)
    TARGET_DIR="${SCAN_DIR:-$REPO_ROOT}"
    while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        matches="$(scan_file "$file")"
        if [[ -n "$matches" ]]; then
            VIOLATION_FILES=$((VIOLATION_FILES + 1))
            while IFS=: read -r lineno content; do
                VIOLATIONS=$((VIOLATIONS + 1))
                category="$(classify_match "$content")"
                VIOLATION_DETAILS="${VIOLATION_DETAILS}  ${file}:${lineno}: [${category}]\n"
            done <<< "$matches"
        fi
    done < <(find "$TARGET_DIR" -type f \( -name '*.sh' -o -name '*.md' -o -name '*.yaml' -o -name '*.yml' -o -name '*.json' -o -name '*.py' -o -name '*.txt' -o -name '*.toml' \) 2>/dev/null)

    if [[ "$VIOLATIONS" -gt 0 ]]; then
        echo "RANGE-ID VIOLATIONS: $VIOLATIONS in $VIOLATION_FILES files"
        echo ""
        printf '%b' "$VIOLATION_DETAILS"
        echo ""
        echo "Run without --ci for full match details locally."
        exit 1
    else
        echo "CLEAN: no range identifiers found"
        exit 0
    fi
else
    # Pre-commit mode: check staged files, show full details for developer
    while IFS= read -r file; do
        [[ -z "$file" ]] && continue
        matches="$(scan_file "$file")"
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
fi
