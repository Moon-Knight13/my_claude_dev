#!/usr/bin/env bash
# cred-guard-secret.sh — PreToolUse guard for request_secret.
#
# Blocks request_secret calls that request range service credentials
# (Nexus, GitLab, Providentia). These credentials must never enter
# model context — use Ansible vault or operator-run scripts.
#
# Active in modes: red-dev, green-dev, red-team, purple
set -euo pipefail
trap 'exit 2' ERR

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
MODE_FILE="$PROJECT_DIR/.claude/.active-mode"

# --- Mode check ---
GUARDED_MODES="red-dev green-dev red-team purple"

if [[ -f "$MODE_FILE" ]]; then
    OVERRIDE_DIR="$PROJECT_DIR/.claude/.mode-overrides"
    SESSION_ID="${CLAUDE_CODE_SESSION_ID:-}"
    if [[ -n "$SESSION_ID" && -f "$OVERRIDE_DIR/$SESSION_ID" ]]; then
        MODE="$(cat "$OVERRIDE_DIR/$SESSION_ID" 2>/dev/null)"
    else
        MODE="$(cat "$MODE_FILE" 2>/dev/null)"
    fi
else
    exit 0
fi

mode_guarded=false
for m in $GUARDED_MODES; do
    [[ "$MODE" == "$m" ]] && mode_guarded=true && break
done
$mode_guarded || exit 0

# --- Read tool input ---
input="$(cat)"
label_and_reason="$(printf '%s' "$input" | python3 -I -c '
import sys, json
try:
    ti = json.load(sys.stdin).get("tool_input", {})
    print((ti.get("label", "") + " " + ti.get("reason", "")).lower())
except Exception:
    print("")
' 2>/dev/null || true)"

# --- Check for range credential keywords ---
RANGE_KEYWORDS="nexus|repo\.crp|git\.crp|gitlab.*crp|providentia|range.*password|range.*token|range.*credential|crp\.cr14"

if printf '%s' "$label_and_reason" | grep -qiE "$RANGE_KEYWORDS"; then
    python3 -I -c '
import json
reason = "Range credential guard: request_secret for range service credentials blocked. Range credentials must never enter model context. Use Ansible vault for deploy-time auth or write a script for operator to run."
out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": reason}}
print(json.dumps(out))
'
    exit 0
fi

exit 0
