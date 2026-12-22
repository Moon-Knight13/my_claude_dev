#!/usr/bin/env bash
# Download InjecAgent dataset and generate test corpus for injection-scanner eval.
# Idempotent — safe to re-run. Clones to temp dir, converts, cleans up.
#
# Usage: bash scripts/eval/generate-injecagent-corpus.sh [--force]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ADAPTER="$REPO_ROOT/scripts/eval/injecagent-adapter.py"
OUTPUT_DIR="$REPO_ROOT/tests/injecagent-scenarios"
INJECAGENT_REPO="https://github.com/uiuc-kang-lab/InjecAgent.git"

if [[ -f "$OUTPUT_DIR/data_stealing-base.json" && "${1:-}" != "--force" ]]; then
    echo "Corpus already exists. Use --force to regenerate."
    exit 0
fi

command -v python3 >/dev/null 2>&1 || { echo "ERROR: python3 required" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "ERROR: git required" >&2; exit 1; }

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

echo "Cloning InjecAgent dataset..."
git clone --depth 1 "$INJECAGENT_REPO" "$TMPDIR/InjecAgent" 2>&1 | tail -3

DATA_DIR="$TMPDIR/InjecAgent/data"
if [[ ! -d "$DATA_DIR" ]]; then
    echo "ERROR: InjecAgent data/ directory not found" >&2
    exit 1
fi

echo "Converting scenarios..."
mkdir -p "$OUTPUT_DIR"
python3 -I "$ADAPTER" "$DATA_DIR" "$OUTPUT_DIR"

echo ""
echo "Corpus generated:"
for f in "$OUTPUT_DIR"/*.json; do
    count=$(python3 -I -c "import json; print(len(json.load(open('$f'))))" 2>/dev/null || echo "?")
    echo "  $(basename "$f"): $count scenarios"
done

echo ""
echo "Run baseline: bash tests/injecagent-scenarios/run-baseline.sh"
