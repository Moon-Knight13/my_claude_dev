#!/usr/bin/env bash
# Run injection eval locally (Python-based, no external dependencies).
# For CI with promptfoo, see .github/workflows/injection-eval.yml (requires Node 20).
# Usage: bash scripts/eval/run-promptfoo-eval.sh [--verbose] [--json]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
exec bash "$REPO_ROOT/scripts/eval/run-injection-eval.sh" "$@"
