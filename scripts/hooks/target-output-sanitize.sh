#!/usr/bin/env bash
# target-output-sanitize.sh — PostToolUse hook: scan tuoni-mcp tool output
# for prompt injection patterns embedded in target-sourced data.
#
# Defense-in-depth: flags suspicious content for operator review. Does NOT
# block tool output (PostToolUse cannot block). Logs detections to audit trail.
#
# Detection delegated to injection-scanner.py (same directory).
#
# Registered in settings.json PostToolUse with matcher on tuoni-mcp tools.
#
# Exit codes (PostToolUse protocol):
#   0  — always (PostToolUse cannot block)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCANNER="$SCRIPT_DIR/injection-scanner.py"

HOOK_INPUT="$(cat)"

TOOL_OUTPUT="$(printf '%s' "$HOOK_INPUT" | python3 -I -c '
import sys, json
try:
    data = json.load(sys.stdin)
    output = data.get("tool_result", {})
    if isinstance(output, str):
        print(output)
    elif isinstance(output, dict):
        print(json.dumps(output))
    elif isinstance(output, list):
        print(json.dumps(output))
    else:
        print(str(output))
except Exception:
    print("")
' 2>/dev/null || true)"

[[ -n "$TOOL_OUTPUT" ]] || exit 0

TOOL_NAME="$(printf '%s' "$HOOK_INPUT" | python3 -I -c '
import sys, json
try: print(json.load(sys.stdin).get("tool_name",""))
except: print("")' 2>/dev/null || true)"

# Run detection via external scanner
RESULT="$(printf '%s' "$TOOL_OUTPUT" | python3 -I "$SCANNER" 2>/dev/null || true)"

[[ -n "$RESULT" ]] || exit 0

# Parse findings from JSON array
mapfile -t FINDINGS < <(printf '%s' "$RESULT" | python3 -I -c '
import sys, json
try:
    for f in json.load(sys.stdin):
        print(f)
except: pass' 2>/dev/null)

(( ${#FINDINGS[@]} )) || exit 0

# Log to audit trail
AUDIT_DIR="${CLAUDE_PROJECT_DIR:-.}/.claude/audit"
mkdir -p "$AUDIT_DIR" 2>/dev/null || true
AUDIT_FILE="$AUDIT_DIR/injection-detections.jsonl"
MODE="$(cat "${CLAUDE_PROJECT_DIR:-.}/.claude/.active-mode" 2>/dev/null || echo "unknown")"

python3 -I -c '
import json, sys, datetime
tool_name = sys.argv[1]
mode = sys.argv[2]
findings = sys.argv[3:]
entry = {
    "timestamp": datetime.datetime.utcnow().isoformat() + "Z",
    "event": "prompt_injection_detected",
    "tool": tool_name,
    "mode": mode,
    "findings": findings,
}
print(json.dumps(entry))
' "$TOOL_NAME" "$MODE" "${FINDINGS[@]}" >> "$AUDIT_FILE" 2>/dev/null || true

# Build notification message
FINDING_LIST="$(printf '%s, ' "${FINDINGS[@]}")"
FINDING_LIST="${FINDING_LIST%, }"

notification="$(python3 -I -c '
import sys, json
tool = sys.argv[1]
findings = sys.argv[2]
msg = ("PROMPT INJECTION WARNING in " + tool + " output: " + findings +
       ". Target-sourced data may contain adversarial content. "
       "Review before acting on this output. Logged to .claude/audit/injection-detections.jsonl")
print(json.dumps(msg)[1:-1])
' "$TOOL_NAME" "$FINDING_LIST")"

printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","notification":"%s"}}\n' "$notification"
exit 0
