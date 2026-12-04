#!/usr/bin/env bash
# install-vllm.sh — Provision vLLM via Docker for local inference with tool-call support.
#
# Uses AMD's gfx1150-specific ROCm Docker image — no system ROCm install needed.
# Replaces Ollama as primary local inference server. Ollama remains Tier 3.
#
# Usage: scripts/host/install-vllm.sh [start|stop|status|setup]
#   setup  — first-time: pull image, download model, create compose file (default)
#   start  — start vLLM container
#   stop   — stop vLLM container
#   status — check health
#
# Part of issue #537 (vLLM local inference with tool-call support).
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
VLLM_DIR="$PROJECT_DIR/config/vllm"
COMPOSE_FILE="$VLLM_DIR/docker-compose.yml"
LOAD_ENV="$PROJECT_DIR/scripts/lib/load-env.sh"

VLLM_IMAGE="rocm/vllm:rocm7.13.0_gfx1150_ubuntu24.04_py3.13_pytorch_2.10.0_vllm_0.19.1"
VLLM_PORT=8100
MODEL_ID="criscar22/Qwen2.5-Coder-14B-Instruct-abliterated"
MODEL_CACHE="$HOME/.cache/huggingface"
TOOL_PARSER_DIR="$VLLM_DIR/tool-parser"
TOOL_PARSER_REPO="https://github.com/hanXen/vllm-qwen2.5-coder-tool-parser"

# Load credentials from .env
if [[ -f "$LOAD_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$LOAD_ENV" 2>/dev/null || true
fi

check_prerequisites() {
    local failed=0

    if ! command -v docker &>/dev/null; then
        echo "ERROR: Docker not installed." >&2
        failed=1
    fi

    if [[ ! -e /dev/kfd ]]; then
        echo "ERROR: /dev/kfd not found. AMD GPU kernel driver (amdgpu) not loaded." >&2
        failed=1
    fi

    if [[ ! -d /dev/dri ]]; then
        echo "ERROR: /dev/dri not found." >&2
        failed=1
    fi

    local ttm_limit
    ttm_limit="$(cat /sys/module/ttm/parameters/pages_limit 2>/dev/null || echo '0')"
    if [[ "$ttm_limit" -lt 12582912 ]]; then
        echo "WARNING: ttm.pages_limit=$ttm_limit (need 12582912 for iGPU inference)"
        echo "  Add to /etc/default/grub GRUB_CMDLINE_LINUX: ttm.pages_limit=12582912"
        echo "  Then: sudo update-grub && reboot"
        echo ""
    fi

    if [[ $failed -ne 0 ]]; then
        exit 1
    fi
}

cmd_setup() {
    echo "=== vLLM Docker Setup ==="
    echo "Image: $VLLM_IMAGE"
    echo "Model: $MODEL_ID"
    echo "Port:  $VLLM_PORT"
    echo ""

    check_prerequisites

    # Pull Docker image
    echo "[1/4] Pulling vLLM Docker image..."
    docker pull "$VLLM_IMAGE"

    # Clone tool-call parser
    echo "[2/4] Installing Qwen2.5-Coder tool-call parser..."
    mkdir -p "$VLLM_DIR"
    if [[ -d "$TOOL_PARSER_DIR" ]]; then
        git -C "$TOOL_PARSER_DIR" pull --ff-only 2>/dev/null || true
    else
        git clone "$TOOL_PARSER_REPO" "$TOOL_PARSER_DIR"
    fi

    # Download model weights
    echo "[3/4] Downloading model weights (first run only)..."
    mkdir -p "$MODEL_CACHE"
    if [[ -z "${HF_TOKEN:-}" ]]; then
        echo "  ERROR: HF_TOKEN not set. Add to .env and retry." >&2
        echo "  Get token from https://huggingface.co/settings/tokens" >&2
        exit 1
    fi
    docker run --rm \
        -e "HF_TOKEN=${HF_TOKEN}" \
        -v "$MODEL_CACHE:/root/.cache/huggingface" \
        "$VLLM_IMAGE" \
        python3 -c "
from huggingface_hub import snapshot_download
snapshot_download('$MODEL_ID', ignore_patterns=['*.gguf'])
print('Model cached.')
"

    # Create docker-compose.yml
    echo "[4/4] Creating docker-compose.yml..."
    cat > "$COMPOSE_FILE" << YAML
services:
  vllm:
    image: $VLLM_IMAGE
    container_name: vllm-failover
    restart: unless-stopped
    ports:
      - "127.0.0.1:${VLLM_PORT}:${VLLM_PORT}"
    devices:
      - /dev/kfd:/dev/kfd
      - /dev/dri:/dev/dri
    group_add:
      - "$(getent group video | cut -d: -f3)"
      - "$(getent group render | cut -d: -f3)"
    environment:
      - HSA_OVERRIDE_GFX_VERSION=11.0.0
      - HIP_VISIBLE_DEVICES=0
      - HF_TOKEN=\${HF_TOKEN}
    volumes:
      - ${MODEL_CACHE}:/root/.cache/huggingface:ro
      - ${TOOL_PARSER_DIR}:/opt/tool-parser:ro
    entrypoint: ["bash", "-c"]
    command:
      - |
        pip uninstall vllm -y 2>&1 | tail -1
        pip install --no-deps --force-reinstall --index-url https://rocm.frameworks.amd.com/whl/gfx1150/ 'vllm==0.19.1.dev3+rocm7.13.0.g72ed2b398.d20260513' 2>&1 | tail -3
        python -m vllm.entrypoints.openai.api_server \\
          --model $MODEL_ID \\
          --host 0.0.0.0 \\
          --port $VLLM_PORT \\
          --max-model-len 16384 \\
          --gpu-memory-utilization 0.85 \\
          --tool-parser-plugin /opt/tool-parser/qwen2_5_coder_tool_parser.py \\
          --tool-call-parser qwen2_5_coder \\
          --enable-auto-tool-choice \\
          --dtype auto \\
          --trust-remote-code
    deploy:
      resources:
        limits:
          memory: 70G
    shm_size: '4g'
    security_opt:
      - seccomp=unconfined
YAML

    echo ""
    echo "=== Setup Complete ==="
    echo ""
    echo "Start:  $0 start"
    echo "Stop:   $0 stop"
    echo "Status: $0 status"
    echo "Logs:   docker logs -f vllm-failover"
    echo ""
    echo "API will be at http://localhost:${VLLM_PORT}/v1"
    echo "Update OpenCode config baseURL to http://localhost:${VLLM_PORT}/v1"
}

cmd_start() {
    if [[ ! -f "$COMPOSE_FILE" ]]; then
        echo "Run '$0 setup' first." >&2
        exit 1
    fi
    check_prerequisites
    echo "Starting vLLM..."
    docker compose -f "$COMPOSE_FILE" up -d

    echo "Waiting for model load (1-3 min)..."
    local elapsed=0
    while [[ $elapsed -lt 180 ]]; do
        if curl -sf "http://localhost:${VLLM_PORT}/v1/models" &>/dev/null; then
            echo ""
            echo "vLLM ready!"
            curl -sf "http://localhost:${VLLM_PORT}/v1/models" | python3 -I -c '
import json, sys
for m in json.load(sys.stdin).get("data", []):
    print(f"  Model: {m[\"id\"]}")
'
            return 0
        fi
        sleep 5
        elapsed=$((elapsed + 5))
        printf '  %ds / 180s ...\r' "$elapsed"
    done
    echo ""
    echo "WARNING: vLLM not ready after 180s. Check: docker logs -f vllm-failover"
    exit 2
}

cmd_stop() {
    if [[ ! -f "$COMPOSE_FILE" ]]; then
        echo "Nothing to stop." >&2
        exit 0
    fi
    docker compose -f "$COMPOSE_FILE" down
    echo "vLLM stopped."
}

cmd_status() {
    if ! docker ps --format '{{.Names}}' | grep -q vllm-failover; then
        echo "STATUS: not_running"
        exit 1
    fi
    if curl -sf "http://localhost:${VLLM_PORT}/v1/models" &>/dev/null; then
        echo "STATUS: ready"
        curl -sf "http://localhost:${VLLM_PORT}/v1/models" | python3 -I -c '
import json, sys
for m in json.load(sys.stdin).get("data", []):
    print(f"  Model: {m[\"id\"]}")
'
        exit 0
    else
        echo "STATUS: starting (container running, model loading)"
        exit 2
    fi
}

case "${1:-setup}" in
    setup)  cmd_setup ;;
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    *)
        echo "Usage: $0 <setup|start|stop|status>" >&2
        exit 1
        ;;
esac
