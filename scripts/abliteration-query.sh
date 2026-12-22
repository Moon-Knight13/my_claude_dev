#!/usr/bin/env bash
# abliteration-query.sh — Query abliteration.ai API from within a running thread.
#
# Pattern A (hybrid thread): Opus thread calls this for content Claude refuses.
# Always uses reasoning_effort: low to prevent reasoning runaway.
#
# Usage:
#   abliteration-query.sh "prompt text"
#   abliteration-query.sh -s "system prompt" "user prompt"
#   abliteration-query.sh -m large-v2 "prompt"      # model override
#   abliteration-query.sh -j "prompt"                # JSON mode
#   abliteration-query.sh -t tools.json "prompt"     # with tool definitions
#   echo "prompt" | abliteration-query.sh -           # read from stdin
#
# Environment:
#   ABLITERATION_API_KEY — required (from vault-per-mode or env)
#   ABLITERATION_MODEL   — override default model
#
# Exit codes: 0=success, 1=error, 2=no credits, 3=rate limited
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/load-env.sh
[[ -f "$SCRIPT_DIR/lib/load-env.sh" ]] && source "$SCRIPT_DIR/lib/load-env.sh"

API_URL="https://api.abliteration.ai/v1/chat/completions"
DEFAULT_MODEL="abliterated-model-large-flash-v2"
MAX_TOKENS=8192
REASONING_EFFORT="low"

SYSTEM_PROMPT=""
MODEL="${ABLITERATION_MODEL:-$DEFAULT_MODEL}"
JSON_MODE=false
TOOLS_FILE=""
RAW_OUTPUT=false

usage() {
    echo "Usage: abliteration-query.sh [-s system] [-m model] [-j] [-t tools.json] [-n max_tokens] [-r] prompt"
    echo "  -s  System prompt"
    echo "  -m  Model (default: $DEFAULT_MODEL)"
    echo "  -j  JSON output mode"
    echo "  -t  Tool definitions file (JSON)"
    echo "  -n  Max tokens (default: $MAX_TOKENS)"
    echo "  -r  Raw JSON response (not just content)"
    echo "  -   Read prompt from stdin"
    exit 1
}

while getopts "s:m:jt:n:rh" opt; do
    case $opt in
        s) SYSTEM_PROMPT="$OPTARG" ;;
        m) case "$OPTARG" in
               flash-v2|flash)  MODEL="abliterated-model-large-flash-v2" ;;
               large-v2|large)  MODEL="abliterated-model-large-v2" ;;
               base)            MODEL="abliterated-model" ;;
               *)               MODEL="$OPTARG" ;;
           esac ;;
        j) JSON_MODE=true ;;
        t) TOOLS_FILE="$OPTARG" ;;
        n) MAX_TOKENS="$OPTARG" ;;
        r) RAW_OUTPUT=true ;;
        h) usage ;;
        *) usage ;;
    esac
done
shift $((OPTIND - 1))

if [[ "${1:-}" == "-" ]]; then
    PROMPT="$(cat)"
elif [[ -n "${1:-}" ]]; then
    PROMPT="$1"
else
    echo "ERROR: No prompt provided." >&2
    usage
fi

if [[ -z "${ABLITERATION_API_KEY:-}" ]]; then
    echo "ERROR: ABLITERATION_API_KEY not set." >&2
    echo "Set via vault-per-mode or: export ABLITERATION_API_KEY=sk-..." >&2
    exit 1
fi

build_messages() {
    local msgs="["
    if [[ -n "$SYSTEM_PROMPT" ]]; then
        msgs+="{\"role\":\"system\",\"content\":$(printf '%s' "$SYSTEM_PROMPT" | python3 -Ic 'import json,sys;print(json.dumps(sys.stdin.read()))')},"
    fi
    msgs+="{\"role\":\"user\",\"content\":$(printf '%s' "$PROMPT" | python3 -Ic 'import json,sys;print(json.dumps(sys.stdin.read()))')}"
    msgs+="]"
    echo "$msgs"
}

build_request() {
    local req="{\"model\":\"$MODEL\",\"max_tokens\":$MAX_TOKENS,\"reasoning_effort\":\"$REASONING_EFFORT\""
    req+=",\"messages\":$(build_messages)"

    if $JSON_MODE; then
        req+=",\"response_format\":{\"type\":\"json_object\"}"
    fi

    if [[ -n "$TOOLS_FILE" && -f "$TOOLS_FILE" ]]; then
        req+=",\"tools\":$(cat "$TOOLS_FILE")"
    fi

    req+="}"
    echo "$req"
}

RESPONSE=$(curl -sS --max-time 120 "$API_URL" \
    -H "Authorization: Bearer $ABLITERATION_API_KEY" \
    -H "Content-Type: application/json" \
    -d "$(build_request)" 2>&1)

if ! echo "$RESPONSE" | python3 -Ic 'import json,sys;json.load(sys.stdin)' 2>/dev/null; then
    echo "ERROR: Non-JSON response from API:" >&2
    echo "$RESPONSE" >&2
    exit 1
fi

ERROR_CODE=$(echo "$RESPONSE" | python3 -Ic '
import json,sys
r = json.load(sys.stdin)
if "error" in r:
    print(r["error"].get("code","unknown"))
else:
    print("")
')

if [[ -n "$ERROR_CODE" ]]; then
    ERROR_MSG=$(echo "$RESPONSE" | python3 -Ic '
import json,sys
r = json.load(sys.stdin)
print(r["error"].get("message","Unknown error"))
')
    echo "ERROR [$ERROR_CODE]: $ERROR_MSG" >&2
    case "$ERROR_CODE" in
        insufficient_credits) exit 2 ;;
        rate_limit*|too_many*) exit 3 ;;
        *) exit 1 ;;
    esac
fi

if $RAW_OUTPUT; then
    echo "$RESPONSE"
else
    echo "$RESPONSE" | python3 -Ic '
import json, sys
r = json.load(sys.stdin)
c = r["choices"][0]
msg = c["message"]
if msg.get("tool_calls"):
    for tc in msg["tool_calls"]:
        fn = tc["function"]
        name = fn["name"]
        args = fn["arguments"]
        print(f"TOOL_CALL: {name}({args})")
content = msg.get("content")
if content:
    print(content)
elif not msg.get("tool_calls"):
    u = r.get("usage", {})
    cd = u.get("completion_tokens_details", {})
    rt = cd.get("reasoning_tokens", 0)
    ct = u.get("completion_tokens", 0)
    print(f"WARNING: No content. Reasoning used {rt}/{ct} tokens.", file=sys.stderr)
    sys.exit(1)
'
fi
