#!/usr/bin/env bash
# test-agentdojo-e2e.sh — run AgentDojo E2E injection scenarios.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
bash "$REPO_ROOT/tests/agentdojo-e2e/run-e2e.sh"
