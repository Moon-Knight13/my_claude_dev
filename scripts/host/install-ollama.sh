#!/usr/bin/env bash
# install-ollama.sh — Provision Ollama for local model failover.
#
# Idempotent: safe to re-run. Installs Ollama, configures systemd,
# pulls models, creates custom Modelfile with coding-optimized params.
#
# Usage: sudo scripts/host/install-ollama.sh
#
# Part of epic #474 (failover design), story #534 (local Ollama tier).
set -euo pipefail

OLLAMA_VERSION="${OLLAMA_VERSION:-latest}"
MODEL_BASE="huihui_ai/qwen2.5-coder-abliterate:14b"
MODEL_CUSTOM="failover-coder"
MODELFILE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../config/ollama" && pwd)"
MODELFILE="$MODELFILE_DIR/Modelfile.failover"

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: Run with sudo." >&2
    exit 1
fi

REAL_USER="${SUDO_USER:-$(logname 2>/dev/null || echo chris)}"

echo "=== Ollama Provisioning ==="
echo "Host: $(hostname)"
echo "RAM: $(free -h | awk '/Mem:/{print $2}')"
echo "User: $REAL_USER"
echo ""

# Step 1: Install Ollama
if command -v ollama &>/dev/null; then
    CURRENT_VER="$(ollama --version 2>&1 | grep -oP '[\d.]+' | head -1)"
    echo "[1/6] Ollama already installed: v${CURRENT_VER}"
else
    echo "[1/6] Installing Ollama..."
    curl -fsSL https://ollama.com/install.sh | sh
    echo "  Installed: $(ollama --version 2>&1)"
fi

# Step 2: Configure systemd overrides
echo "[2/6] Configuring systemd..."
mkdir -p /etc/systemd/system/ollama.service.d

cat > /etc/systemd/system/ollama.service.d/failover.conf << 'OVERRIDE'
[Service]
# Limit RAM to 70GB — leave 20GB+ for OS, Claude Code, MCP servers
MemoryMax=70G
MemoryHigh=65G

# Single model, single request at a time (failover = degraded mode)
Environment="OLLAMA_NUM_PARALLEL=1"
Environment="OLLAMA_MAX_LOADED_MODELS=1"

# Keep model loaded 30min between requests (engagement pauses)
Environment="OLLAMA_KEEP_ALIVE=30m"

# Bind to localhost only — no network exposure
Environment="OLLAMA_HOST=127.0.0.1:11434"

# Enable AMD iGPU for inference acceleration (Ollama drops iGPUs by default)
Environment="OLLAMA_IGPU_ENABLE=1"
Environment="HSA_OVERRIDE_GFX_VERSION=11.0.0"
OVERRIDE

systemctl daemon-reload
systemctl enable ollama
systemctl restart ollama

# Wait for Ollama to be ready
echo "  Waiting for Ollama service..."
for _ in $(seq 1 30); do
    if curl -sf http://localhost:11434/api/tags &>/dev/null; then
        echo "  Service ready."
        break
    fi
    sleep 1
done

# Step 3: Pull base model
echo "[3/6] Pulling base model: $MODEL_BASE"
echo "  This downloads ~9GB. May take 5-15 min on first run."
sudo -u "$REAL_USER" ollama pull "$MODEL_BASE"

# Step 4: Create custom model from Modelfile
if [[ -f "$MODELFILE" ]]; then
    echo "[4/6] Creating custom model: $MODEL_CUSTOM"
    sudo -u "$REAL_USER" ollama create "$MODEL_CUSTOM" -f "$MODELFILE"
else
    echo "[4/6] SKIP: Modelfile not found at $MODELFILE"
    echo "  Create it and run: ollama create $MODEL_CUSTOM -f $MODELFILE"
fi

# Step 5: Provision tool-call proxy service
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROXY_UNIT="$SCRIPT_DIR/ollama-tool-proxy.service"

if [[ -f "$PROXY_UNIT" ]]; then
    echo "[5/6] Provisioning tool-call proxy service..."
    cp "$PROXY_UNIT" /etc/systemd/system/
    systemctl daemon-reload
    systemctl enable --now ollama-tool-proxy
    echo "  Proxy service enabled and started."
else
    echo "[5/6] SKIP: Service file not found at $PROXY_UNIT"
    echo "  Copy ollama-tool-proxy.service to scripts/host/ and re-run."
fi

# Step 6: Verify
echo "[6/6] Verifying..."
echo "  Services:"
systemctl is-enabled ollama ollama-tool-proxy 2>/dev/null || true
echo ""
echo "  Models:"
sudo -u "$REAL_USER" ollama list
echo ""
echo "  Health:"
curl -sf http://localhost:11434/api/tags | python3 -I -c '
import json, sys
d = json.load(sys.stdin)
models = d.get("models", [])
print(f"  {len(models)} model(s) loaded")
for m in models:
    size_gb = m.get("size", 0) / (1024**3)
    print(f"    {m[\"name\"]}: {size_gb:.1f}GB")
' 2>/dev/null || echo "  API not responding"

echo ""
echo "=== Done ==="
echo ""
echo "Test:  ollama run $MODEL_CUSTOM 'Write a python hello world'"
echo "API:   curl http://localhost:11434/v1/chat/completions"
echo "Proxy: curl http://localhost:8100/v1/chat/completions"
echo ""
echo "OpenCode config already points to localhost:11434/v1."
echo "Tool-call proxy available on port 8100."
echo "Restart T3 to pick up local model in provider list."
