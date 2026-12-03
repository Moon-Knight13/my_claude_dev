#!/usr/bin/env bash
# failover-opencode-config.sh — Set OpenCode provider baseURL to active RunPod pod.
#
# Usage: failover-opencode-config.sh [endpoint_url]
#   If no URL given, reads from failover.sh status output.
#   Writes to both repo config and ~/.config/opencode/opencode.json.
#
# Part of epic #474 (RunPod failover design).
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CONFIG_REPO="$PROJECT_DIR/config/opencode/opencode.json"
CONFIG_HOME="$HOME/.config/opencode/opencode.json"
POD_ID_FILE="$HOME/.failover-pod-id"

if [[ -n "${1:-}" ]]; then
    ENDPOINT="$1"
elif [[ -f "$POD_ID_FILE" ]]; then
    POD_ID="$(cat "$POD_ID_FILE")"
    ENDPOINT="https://${POD_ID}-8000.proxy.runpod.net/v1"
    echo "Using pod $POD_ID endpoint: $ENDPOINT"
else
    echo "ERROR: No endpoint URL given and no active pod found." >&2
    echo "Usage: failover-opencode-config.sh <endpoint_url>" >&2
    echo "   or: failover.sh start  (creates pod first)" >&2
    exit 1
fi

update_config() {
    local config_file="$1"
    if [[ ! -f "$config_file" ]]; then
        echo "SKIP: $config_file not found" >&2
        return
    fi

    python3 -I -c '
import json, sys

config_file = sys.argv[1]
endpoint = sys.argv[2]

with open(config_file) as f:
    config = json.load(f)

if "providers" in config and "runpod" in config["providers"]:
    config["providers"]["runpod"]["settings"]["baseURL"] = endpoint
    with open(config_file, "w") as f:
        json.dump(config, f, indent=2)
        f.write("\n")
    print(f"Updated: {config_file}")
    print(f"  baseURL = {endpoint}")
else:
    print(f"ERROR: No providers.runpod in {config_file}", file=sys.stderr)
    sys.exit(1)
' "$config_file" "$ENDPOINT"
}

update_config "$CONFIG_REPO"
update_config "$CONFIG_HOME"

echo ""
echo "OpenCode RunPod provider configured."
echo "Restart T3 or OpenCode to pick up new endpoint."
