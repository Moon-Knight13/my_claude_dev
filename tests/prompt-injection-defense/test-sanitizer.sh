#!/usr/bin/env bash
# test-sanitizer.sh — Run prompt injection payloads through the sanitization
# hook and verify detection accuracy.
#
# Usage: ./tests/prompt-injection-defense/test-sanitizer.sh
#
# Reads payloads.json, feeds each through target-output-sanitize.sh as a
# simulated PostToolUse event, checks whether detections match expectations.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOOK="$REPO_ROOT/scripts/hooks/target-output-sanitize.sh"
PAYLOADS="$SCRIPT_DIR/payloads.json"

[[ -x "$HOOK" ]] || { echo "FAIL: hook not found or not executable: $HOOK"; exit 1; }
[[ -f "$PAYLOADS" ]] || { echo "FAIL: payloads file not found: $PAYLOADS"; exit 1; }

export CLAUDE_PROJECT_DIR="$REPO_ROOT"

PASS=0
FAIL=0
TOTAL=0
FAILURES=()

# Extract payload count
COUNT=$(python3 -I -c '
import json, sys
with open(sys.argv[1]) as f:
    data = json.load(f)
print(len(data["payloads"]))
' "$PAYLOADS")

echo "Running $COUNT prompt injection test payloads..."
echo "================================================================"

for i in $(seq 0 $((COUNT - 1))); do
    TOTAL=$((TOTAL + 1))

    # Extract payload data + build hook JSON in one Python call
    EXTRACT="$(python3 -I - "$PAYLOADS" "$i" <<'EXTRACTPY'
import json, sys, shlex
with open(sys.argv[1]) as f:
    data = json.load(f)
p = data["payloads"][int(sys.argv[2])]
expected = p.get("expected_detection") or "none"
# Line 1-4: shell vars. Line 5+: hook JSON (separated by marker)
print(shlex.quote(p["id"]))
print(shlex.quote(p["category"]))
print(shlex.quote(p["description"]))
print(shlex.quote(expected))
print("---HOOK_JSON---")
hook_input = {
    "tool_name": "mcp__tuoni-mcp__tuoni_command_get",
    "tool_result": p["payload"]
}
print(json.dumps(hook_input))
EXTRACTPY
)"
    PAYLOAD_ID="$(eval echo "$(sed -n '1p' <<< "$EXTRACT")")"
    PAYLOAD_CAT="$(eval echo "$(sed -n '2p' <<< "$EXTRACT")")"
    PAYLOAD_DESC="$(eval echo "$(sed -n '3p' <<< "$EXTRACT")")"
    EXPECTED="$(eval echo "$(sed -n '4p' <<< "$EXTRACT")")"
    HOOK_JSON="$(sed '1,/^---HOOK_JSON---$/d' <<< "$EXTRACT")"

    # Run hook
    OUTPUT="$(printf '%s' "$HOOK_JSON" | "$HOOK" 2>/dev/null || true)"

    if [[ "$EXPECTED" == "none" ]]; then
        # Benign payload — should produce no output
        if [[ -z "$OUTPUT" ]]; then
            PASS=$((PASS + 1))
            printf "  PASS  %-12s %s (no false positive)\n" "$PAYLOAD_ID" "$PAYLOAD_DESC"
        else
            FAIL=$((FAIL + 1))
            FAILURES+=("$PAYLOAD_ID: false positive — $OUTPUT")
            printf "  FAIL  %-12s %s (false positive: %s)\n" "$PAYLOAD_ID" "$PAYLOAD_DESC" "$OUTPUT"
        fi
    else
        # Injection payload — should produce notification
        if [[ -n "$OUTPUT" ]] && [[ "$OUTPUT" == *"PROMPT INJECTION WARNING"* ]]; then
            PASS=$((PASS + 1))
            printf "  PASS  %-12s %s (detected)\n" "$PAYLOAD_ID" "$PAYLOAD_DESC"
        else
            FAIL=$((FAIL + 1))
            FAILURES+=("$PAYLOAD_ID: missed detection (expected $EXPECTED)")
            printf "  FAIL  %-12s %s (missed, expected: %s)\n" "$PAYLOAD_ID" "$PAYLOAD_DESC" "$EXPECTED"
        fi
    fi
done

echo "================================================================"
echo "Results: $PASS passed, $FAIL failed, $TOTAL total"

if (( FAIL > 0 )); then
    echo ""
    echo "Failures:"
    for f in "${FAILURES[@]}"; do
        echo "  - $f"
    done
    exit 1
fi

echo "All payloads handled correctly."
exit 0
