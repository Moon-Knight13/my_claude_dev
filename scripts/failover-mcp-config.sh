#!/usr/bin/env bash
# failover-mcp-config.sh — Install MCP server config for OpenCode v2 failover.
#
# Resolves path placeholders in config/opencode/mcp-failover.json and writes
# the result to OpenCode's config directory (~/.config/opencode/opencode.json),
# merging MCP servers into the existing provider config.
#
# Run once before first failover. Re-run if vault path or venv changes.
#
# Part of epic #474 (RunPod failover design), story #478 (MCP mirror).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# shellcheck source=scripts/lib/load-env.sh
source "$SCRIPT_DIR/lib/load-env.sh" 2>/dev/null || true

# --- Resolve paths (same logic as setup-mcp-servers.sh) ---
VENV_DIR="$PROJECT_DIR/mcp-servers/.venv"
if [[ -d "$VENV_DIR/bin" ]]; then
    PYTHON_CMD="$VENV_DIR/bin/python3"
else
    PYTHON_CMD="python3"
fi

if [[ -n "${OBSIDIAN_VAULT_PATH:-}" ]]; then
    VAULT_PATH="${OBSIDIAN_VAULT_PATH/#\~/$HOME}"
else
    VAULT_PATH="$HOME/Documents/my_notes"
fi

# --- Source and target files ---
TEMPLATE="$PROJECT_DIR/config/opencode/mcp-failover.json"
TARGET_DIR="$HOME/.config/opencode"
TARGET="$TARGET_DIR/opencode.json"
REPO_CONFIG="$PROJECT_DIR/config/opencode/opencode.json"

if [[ ! -f "$TEMPLATE" ]]; then
    echo "ERROR: MCP failover template not found: $TEMPLATE" >&2
    exit 1
fi

# --- Resolve placeholders ---
resolve_template() {
    sed \
        -e "s|{PROJECT_DIR}|$PROJECT_DIR|g" \
        -e "s|{PYTHON_CMD}|$PYTHON_CMD|g" \
        -e "s|{VAULT_PATH}|$VAULT_PATH|g" \
        "$TEMPLATE"
}

RESOLVED_MCP="$(resolve_template)"

# Validate JSON
if ! echo "$RESOLVED_MCP" | python3 -I -c "import json,sys; json.load(sys.stdin)" 2>/dev/null; then
    echo "ERROR: Resolved template is not valid JSON" >&2
    echo "$RESOLVED_MCP" >&2
    exit 1
fi

# --- Merge into OpenCode config ---
# Take existing provider config and add mcpServers from resolved template.
mkdir -p "$TARGET_DIR"

python3 -I -c '
import json, sys

repo_config_path = sys.argv[1]
target_path = sys.argv[2]
resolved_mcp = json.loads(sys.argv[3])

# Start from repo provider config (has provider + model settings)
with open(repo_config_path) as f:
    config = json.load(f)

# Merge MCP servers
config["mcpServers"] = resolved_mcp.get("mcpServers", {})

with open(target_path, "w") as f:
    json.dump(config, f, indent=2)
    f.write("\n")

server_names = list(config["mcpServers"].keys())
print(f"Written: {target_path}")
print(f"  Provider: runpod")
print(f"  MCP servers ({len(server_names)}): {", ".join(server_names)}")
' "$REPO_CONFIG" "$TARGET" "$RESOLVED_MCP"

echo ""
echo "MCP failover config installed."
echo "Run failover-opencode-config.sh after pod starts to set endpoint URL."
