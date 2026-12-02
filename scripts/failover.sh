#!/usr/bin/env bash
# failover.sh — RunPod pod lifecycle for failover scenarios.
#
# Commands:
#   start   — create pod from template, wait for vLLM healthy, print endpoint
#   stop    — terminate pod (not stop — avoids idle disk charges)
#   status  — check pod state (exit: 0=ready, 1=not running, 2=starting)
#
# Requires RUNPOD_API_KEY in .env or environment.
# Part of epic #474 (RunPod failover design).
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOAD_ENV="$PROJECT_DIR/scripts/lib/load-env.sh"
POD_ID_FILE="$HOME/.failover-pod-id"
RUNPOD_API="https://api.runpod.io/v2"
TEMPLATE_ID="df5a06utpg"
NETWORK_VOLUME_ID="9sqn2rpnum"
DATA_CENTER="EU-RO-1"
POD_NAME="mcd-failover"
HEALTH_TIMEOUT=600
HEALTH_INTERVAL=10

# GPU priority: cheapest first, wide cascade for stock resilience
# All GPUs with 24GB+ VRAM can run Qwen3-Coder-30B AWQ
GPU_PRIORITY=(
    "NVIDIA GeForce RTX 3090"    # $0.22/hr  24GB community
    "NVIDIA RTX A6000"           # $0.33/hr  48GB community
    "NVIDIA GeForce RTX 4090"    # $0.34/hr  24GB community
    "NVIDIA L4"                  # $0.44/hr  24GB secure only
    "NVIDIA GeForce RTX 5090"    # $0.69/hr  32GB community
    "NVIDIA A100 80GB PCIe"      # $1.19/hr  80GB community
    "NVIDIA A100-SXM4-80GB"      # $1.39/hr  80GB community
)

# Load credentials
if [[ -f "$LOAD_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$LOAD_ENV" 2>/dev/null || true
fi

if [[ -z "${RUNPOD_API_KEY:-}" ]]; then
    echo "ERROR: RUNPOD_API_KEY not set. Add to .env or export." >&2
    exit 1
fi

api() {
    local method="$1" path="$2"
    shift 2
    curl -sf --connect-timeout 10 -X "$method" \
        -H "Authorization: Bearer $RUNPOD_API_KEY" \
        -H "Content-Type: application/json" \
        "$RUNPOD_API$path" "$@"
}

get_pod_id() {
    if [[ -f "$POD_ID_FILE" ]]; then
        cat "$POD_ID_FILE"
    else
        echo ""
    fi
}

cmd_start() {
    local existing_id
    existing_id="$(get_pod_id)"
    if [[ -n "$existing_id" ]]; then
        # Check if pod still exists
        local pod_status
        pod_status="$(api GET "/pods/$existing_id" 2>/dev/null | python3 -I -c '
import json, sys
try:
    d = json.load(sys.stdin)
    print(d.get("status", d.get("desiredStatus", "UNKNOWN")))
except Exception:
    print("GONE")
' 2>/dev/null || echo "GONE")"

        if [[ "$pod_status" != "GONE" && "$pod_status" != "UNKNOWN" ]]; then
            echo "Failover pod already exists: $existing_id (status: $pod_status)"
            echo "Run 'failover.sh stop' first, or 'failover.sh status' to check."
            exit 1
        fi
        rm -f "$POD_ID_FILE"
    fi

    echo "Starting failover pod..."

    # Try GPUs in priority order
    local pod_id=""
    for gpu in "${GPU_PRIORITY[@]}"; do
        echo "  Trying: $gpu"

        local response
        response="$(python3 -I -c '
import json, sys

gpu_name = sys.argv[1]
template_id = sys.argv[2]
pod_name = sys.argv[3]
volume_id = sys.argv[4]
data_center = sys.argv[5]

payload = {
    "name": pod_name,
    "templateId": template_id,
    "gpu": {
        "id": gpu_name,
        "count": 1,
        "minVcpuCountPerGpu": 2,
        "minRamPerGpu": 16,
    },
    "disk": 50,
    "cloud": "COMMUNITY",
    "startJupyter": False,
    "startSsh": True,
    "networkVolumeId": volume_id,
    "dataCenterId": data_center,
}

print(json.dumps(payload))
' "$gpu" "$TEMPLATE_ID" "$POD_NAME" "$NETWORK_VOLUME_ID" "$DATA_CENTER" | api POST "/pods" -d @- 2>/dev/null || echo "")"

        if [[ -z "$response" ]]; then
            echo "    No stock or API error."
            continue
        fi

        pod_id="$(printf '%s' "$response" | python3 -I -c '
import json, sys
try:
    d = json.load(sys.stdin)
    pid = d.get("id", "")
    if pid:
        print(pid)
    else:
        err = d.get("error", d.get("message", "unknown error"))
        print("ERROR:" + str(err), file=sys.stderr)
except Exception as e:
    print("ERROR:" + str(e), file=sys.stderr)
' 2>&1)"

        if [[ "$pod_id" == ERROR:* ]]; then
            echo "    ${pod_id#ERROR:}"
            pod_id=""
            continue
        fi

        if [[ -n "$pod_id" ]]; then
            echo "  Pod created: $pod_id ($gpu)"
            break
        fi
    done

    if [[ -z "$pod_id" ]]; then
        echo "ERROR: No GPU available across all tiers." >&2
        echo "Options:" >&2
        echo "  1. Wait 5-10 min and retry" >&2
        echo "  2. Try secure cloud: edit GPU_PRIORITY in this script" >&2
        echo "  3. Fall back to local Ollama: ollama run qwen2.5-coder:32b" >&2
        exit 1
    fi

    printf '%s' "$pod_id" > "$POD_ID_FILE"

    # Wait for vLLM to become healthy
    local proxy_url="https://${pod_id}-8000.proxy.runpod.net/v1"
    echo "Waiting for vLLM at $proxy_url/models ..."

    local elapsed=0
    while [[ $elapsed -lt $HEALTH_TIMEOUT ]]; do
        local models
        models="$(curl -sf --connect-timeout 5 "${proxy_url}/models" 2>/dev/null || echo "")"

        if [[ -n "$models" ]]; then
            local model_count
            model_count="$(printf '%s' "$models" | python3 -I -c '
import json, sys
try:
    d = json.load(sys.stdin)
    data = d.get("data", [])
    print(len(data))
except Exception:
    print(0)
' 2>/dev/null || echo "0")"

            if [[ "$model_count" -gt 0 ]]; then
                echo ""
                echo "vLLM ready. Model loaded."
                echo ""
                echo "RUNPOD_ENDPOINT=${proxy_url}"
                echo "RUNPOD_POD_ID=${pod_id}"
                echo ""
                echo "Next steps:"
                echo "  1. Generate context: scripts/failover-context.sh"
                echo "  2. Launch OpenCode:  opencode"
                return 0
            fi
        fi

        sleep "$HEALTH_INTERVAL"
        elapsed=$((elapsed + HEALTH_INTERVAL))
        printf '  %ds / %ds ...\r' "$elapsed" "$HEALTH_TIMEOUT"
    done

    echo ""
    echo "WARNING: vLLM not ready after ${HEALTH_TIMEOUT}s. Pod is running but model may still be loading." >&2
    echo "Pod ID: $pod_id" >&2
    echo "Check: curl -s ${proxy_url}/models" >&2
    echo "Or terminate: failover.sh stop" >&2
    exit 2
}

cmd_stop() {
    local pod_id
    pod_id="$(get_pod_id)"

    if [[ -z "$pod_id" ]]; then
        echo "No failover pod tracked. Nothing to stop."
        return 0
    fi

    echo "Terminating pod $pod_id ..."

    local response
    response="$(api DELETE "/pods/$pod_id" 2>/dev/null || echo "FAIL")"

    if [[ "$response" == "FAIL" ]]; then
        echo "WARNING: API call failed. Pod may already be gone." >&2
        echo "Check RunPod console: https://www.runpod.io/console/pods" >&2
    else
        echo "Pod $pod_id terminated."
    fi

    rm -f "$POD_ID_FILE"
}

cmd_status() {
    local pod_id
    pod_id="$(get_pod_id)"

    if [[ -z "$pod_id" ]]; then
        echo "STATUS: not_running"
        echo "No failover pod tracked."
        exit 1
    fi

    local pod_data
    pod_data="$(api GET "/pods/$pod_id" 2>/dev/null || echo "")"

    if [[ -z "$pod_data" ]]; then
        echo "STATUS: unknown"
        echo "API query failed for pod $pod_id."
        rm -f "$POD_ID_FILE"
        exit 1
    fi

    python3 -I -c '
import json, sys

try:
    d = json.load(sys.stdin)
except Exception:
    print("STATUS: unknown")
    print("Failed to parse pod data.")
    sys.exit(1)

pod_id = d.get("id", "?")
status = d.get("status", d.get("desiredStatus", "UNKNOWN"))
gpu_obj = d.get("gpu", {}) or {}
gpu_type = gpu_obj.get("id", "?")
runtime = d.get("runtime", {}) or {}
uptime = runtime.get("uptimeInSeconds", 0)

print("STATUS:", end=" ")
if status == "RUNNING":
    if runtime.get("ports") or d.get("ports"):
        print("ready")
        code = 0
    else:
        print("starting")
        code = 2
elif status == "EXITED":
    print("stopped")
    code = 1
else:
    print(status.lower())
    code = 1

print("Pod ID: %s" % pod_id)
print("GPU: %s" % gpu_type)
print("Status: %s" % status)
if uptime:
    mins = uptime // 60
    print("Uptime: %dm" % mins)

proxy_url = "https://%s-8000.proxy.runpod.net/v1" % pod_id
print("Endpoint: %s" % proxy_url)

sys.exit(code)
' <<< "$pod_data"
}

# ── Main dispatcher ──
case "${1:-help}" in
    start)  cmd_start ;;
    stop)   cmd_stop ;;
    status) cmd_status ;;
    help|-h|--help)
        echo "Usage: failover.sh <start|stop|status>"
        echo ""
        echo "  start   Create RunPod pod, wait for vLLM, print endpoint"
        echo "  stop    Terminate pod (saves \$0.34+/hr immediately)"
        echo "  status  Check pod state (exit: 0=ready, 1=not running, 2=starting)"
        echo ""
        echo "Requires RUNPOD_API_KEY in .env"
        ;;
    *)
        echo "Unknown command: $1" >&2
        exit 1
        ;;
esac
