#!/usr/bin/env bash
# cred-guard.sh — PreToolUse Bash guard.
#
# Blocks direct authentication to range services (Nexus, GitLab API,
# Providentia API). Threads must use Ansible vault (deploy-time) or
# operator-run scripts (uploads). The model cannot bypass this hook.
#
# Allowed:
#   - ctp-bridge commands (vault-managed internally)
#   - ssh to deploybox (vault-managed internally)
#   - ansible/ansible-playbook (vault-managed)
#   - Anonymous Nexus reads (no -u / no --upload-file)
#   - range-intel/tuoni MCP tools (auth handled by MCP server config)
#
# Blocked:
#   - curl -u to Nexus (repo.crp.cr14.net)
#   - curl --upload-file to Nexus
#   - curl with Private-Token header to GitLab (git.crp.cr14.net)
#   - curl -u to GitLab
#   - request_secret for range credentials
#
# Active in modes: red-dev, green-dev, red-team, purple
# NOT active in: platform-ops (operator escape hatch)
#
# Exit protocol:
#   0 + deny JSON  = blocked
#   0 + no output  = no opinion (allow)
#   2              = block (error / fail-closed)
set -euo pipefail
trap 'exit 2' ERR

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
MODE_FILE="$PROJECT_DIR/.claude/.active-mode"

# --- Mode check: only enforce in scoped modes ---
GUARDED_MODES="red-dev green-dev red-team purple"

if [[ -f "$MODE_FILE" ]]; then
    # Per-thread mode override
    OVERRIDE_DIR="$PROJECT_DIR/.claude/.mode-overrides"
    SESSION_ID="${CLAUDE_CODE_SESSION_ID:-}"
    if [[ -n "$SESSION_ID" && -f "$OVERRIDE_DIR/$SESSION_ID" ]]; then
        MODE="$(cat "$OVERRIDE_DIR/$SESSION_ID" 2>/dev/null)"
    else
        MODE="$(cat "$MODE_FILE" 2>/dev/null)"
    fi
else
    # No mode set — do not enforce
    exit 0
fi

# Check if current mode is guarded
mode_guarded=false
for m in $GUARDED_MODES; do
    [[ "$MODE" == "$m" ]] && mode_guarded=true && break
done
$mode_guarded || exit 0

# --- Read tool input ---
input="$(cat)"
cmd="$(printf '%s' "$input" | python3 -I -c '
import sys, json
try:
    print(json.load(sys.stdin).get("tool_input", {}).get("command", ""))
except Exception:
    print("")
' 2>/dev/null || true)"

[[ -z "$cmd" ]] && exit 0

# Strip heredoc bodies to avoid matching on example text
cmd_check="$(printf '%s' "$cmd" | sed "/<<[[:space:]]*['\"]\\{0,1\\}EOF/,/^EOF/d")"

# --- Helper: emit deny decision ---
deny() {
    python3 -I -c '
import json, sys
reason = "Range credential guard: " + sys.argv[1]
out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": reason}}
print(json.dumps(out))
' "$1"
    exit 0
}

NEXUS_HOST="repo.crp.cr14.net"
GITLAB_HOST="git.crp.cr14.net"

# --- Nexus: curl -u (direct auth) ---
if printf '%s' "$cmd_check" | grep -qiF "$NEXUS_HOST" &&
   printf '%s' "$cmd_check" | grep -qi 'curl\b'; then

    # Block: curl -u ... repo.crp.cr14.net (authenticated request)
    if printf '%s' "$cmd_check" | grep -qiE '\bcurl\b.*-u\s' ||
       printf '%s' "$cmd_check" | grep -qiE '\bcurl\b.*--user\s'; then
        deny "Direct auth to Nexus ($NEXUS_HOST) blocked. Use Ansible vault for deploy-time auth or write a script for operator to run."
    fi

    # Block: curl --upload-file ... repo.crp.cr14.net (upload)
    if printf '%s' "$cmd_check" | grep -qiE '\bcurl\b.*--upload-file\s'; then
        deny "Upload to Nexus ($NEXUS_HOST) blocked. Nexus uploads are operator-only. Write the upload script; operator will execute it."
    fi

    # Block: curl -T (short form of --upload-file)
    if printf '%s' "$cmd_check" | grep -qiE '\bcurl\b.*\s-T\s'; then
        deny "Upload to Nexus ($NEXUS_HOST) blocked. Nexus uploads are operator-only. Write the upload script; operator will execute it."
    fi
fi

# --- GitLab: direct API auth ---
if printf '%s' "$cmd_check" | grep -qiF "$GITLAB_HOST" &&
   printf '%s' "$cmd_check" | grep -qi 'curl\b'; then

    # Block: curl -u ... git.crp.cr14.net (basic auth)
    if printf '%s' "$cmd_check" | grep -qiE '\bcurl\b.*-u\s' ||
       printf '%s' "$cmd_check" | grep -qiE '\bcurl\b.*--user\s'; then
        deny "Direct auth to GitLab ($GITLAB_HOST) blocked. Use range-intel MCP for reads or Ansible vault for deploy-time writes."
    fi

    # Block: curl -H "Private-Token: ..." git.crp.cr14.net
    if printf '%s' "$cmd_check" | grep -qiE 'Private-Token'; then
        deny "GitLab API token usage blocked. Use range-intel MCP for reads or Ansible vault for deploy-time writes."
    fi

    # Block: curl -H "PRIVATE-TOKEN: ..." (case variation)
    if printf '%s' "$cmd_check" | grep -qiE 'PRIVATE.TOKEN'; then
        deny "GitLab API token usage blocked. Use range-intel MCP for reads or Ansible vault for deploy-time writes."
    fi
fi

# No match — allow
exit 0
