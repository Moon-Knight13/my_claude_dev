#!/usr/bin/env bash
# tuoni-c2-grounding.sh — PreToolUse hook for tuoni MCP payload/listener calls.
#
# Injects a reminder to read the C2 reference doc before proceeding with
# payload delivery or listener operations. Advisory (allow + message),
# not a hard block — the hook returns "allow" with a guidance message.
#
# Matches: tuoni_payload_create, tuoni_payload_download, tuoni_listener_create
# Registered in settings.json PreToolUse with matcher on these tool names.
set -euo pipefail

cat > /dev/null  # consume stdin (hook protocol requires reading it)

# Emit allow with advisory message
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow","userFacingMessage":"Tuoni C2 grounding: Read docs/references/tuoni-c2-reference.md for delivery mechanics. Three mechanisms: staged URI (listener port, unauth), file hosting (listener port, unauth), API download (8443, JWT). Port 8443=API, 12702=web UI, listener port=configurable. Use staged URI as primary delivery — do not start Python HTTP servers."}}\n'
exit 0
