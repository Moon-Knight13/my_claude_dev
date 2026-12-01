#!/usr/bin/env bash
# thread-ledger-hook.sh — PostToolUse hook: auto-log thread dispatches.
#
# Fires after t3_thread_launch, create_threads, delegate_task.
# Extracts threadId, link, and purpose from tool input/result,
# appends entry to the thread dispatch ledger.
#
# Matcher: mcp__t3-code__t3_thread_launch|mcp__t3-code__create_threads|mcp__t3-code__delegate_task
# Exit: always 0 (PostToolUse is informational, cannot block).
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
LEDGER_SCRIPT="$PROJECT_DIR/scripts/thread-ledger.sh"

[[ -x "$LEDGER_SCRIPT" ]] || exit 0

HOOK_INPUT="$(cat)"

python3 -I -c '
import json, sys, subprocess, os

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)

tool_name = data.get("tool_name", "")
tool_input = data.get("tool_input", {})
tool_result = data.get("tool_result", "")

if isinstance(tool_input, str):
    try:
        tool_input = json.loads(tool_input)
    except Exception:
        tool_input = {}

if isinstance(tool_result, str):
    try:
        tool_result = json.loads(tool_result)
    except Exception:
        tool_result = {}

ledger_script = sys.argv[1]
mode_file = sys.argv[2]

mode = ""
try:
    with open(mode_file) as f:
        mode = f.read().strip()
except Exception:
    pass

def extract_thread_info(inp, res):
    thread_id = ""
    link = ""
    purpose = ""

    if isinstance(res, dict):
        thread_id = res.get("threadId", "") or res.get("id", "")
        link = res.get("link", "") or res.get("threadLink", "")
    elif isinstance(res, str):
        for line in res.splitlines():
            if "threadId" in line or "thread:" in line:
                parts = line.split(":", 1)
                if len(parts) > 1:
                    thread_id = parts[1].strip().strip("\"")
                    break

    if isinstance(inp, dict):
        purpose = inp.get("message", "") or inp.get("prompt", "") or inp.get("task", "")
        if isinstance(purpose, str) and len(purpose) > 200:
            purpose = purpose[:200] + "..."

    return thread_id, link, purpose

if tool_name == "mcp__t3-code__t3_thread_launch":
    thread_id, link, purpose = extract_thread_info(tool_input, tool_result)
    if purpose:
        cmd = [ledger_script, "log", "--purpose", purpose]
        if mode:
            cmd += ["--mode", mode]
        if thread_id:
            cmd += ["--thread-id", thread_id]
        if link:
            cmd += ["--link", link]
        subprocess.run(cmd, capture_output=True, timeout=5)

elif tool_name == "mcp__t3-code__create_threads":
    threads = tool_input.get("threads", [])
    results = tool_result if isinstance(tool_result, list) else [tool_result] if tool_result else []

    for i, t in enumerate(threads):
        if not isinstance(t, dict):
            continue
        purpose = t.get("message", "") or t.get("prompt", "") or ""
        if isinstance(purpose, str) and len(purpose) > 200:
            purpose = purpose[:200] + "..."
        thread_id = ""
        link = ""
        if i < len(results) and isinstance(results[i], dict):
            thread_id = results[i].get("threadId", "") or results[i].get("id", "")
            link = results[i].get("link", "") or results[i].get("threadLink", "")
        if purpose:
            cmd = [ledger_script, "log", "--purpose", purpose]
            if mode:
                cmd += ["--mode", mode]
            if thread_id:
                cmd += ["--thread-id", thread_id]
            if link:
                cmd += ["--link", link]
            subprocess.run(cmd, capture_output=True, timeout=5)

elif tool_name == "mcp__t3-code__delegate_task":
    thread_id, link, purpose = extract_thread_info(tool_input, tool_result)
    if not purpose:
        purpose = tool_input.get("description", "") or "delegate_task"
    if purpose:
        cmd = [ledger_script, "log", "--purpose", purpose]
        if mode:
            cmd += ["--mode", mode]
        if thread_id:
            cmd += ["--thread-id", thread_id]
        if link:
            cmd += ["--link", link]
        subprocess.run(cmd, capture_output=True, timeout=5)
' "$LEDGER_SCRIPT" "$PROJECT_DIR/.claude/.active-mode" <<< "$HOOK_INPUT"

exit 0
