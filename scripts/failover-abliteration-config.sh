#!/usr/bin/env bash
# failover-abliteration-config.sh — Configure abliteration.ai as failover provider.
#
# Usage:
#   failover-abliteration-config.sh status   — check API key + credits
#   failover-abliteration-config.sh test     — run smoke test
#   failover-abliteration-config.sh models   — list available models
#
# Requires ABLITERATION_API_KEY in environment (from vault-per-mode).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/load-env.sh
[[ -f "$SCRIPT_DIR/lib/load-env.sh" ]] && source "$SCRIPT_DIR/lib/load-env.sh"

API_URL="https://api.abliteration.ai/v1"

if [[ -z "${ABLITERATION_API_KEY:-}" ]]; then
    echo "ERROR: ABLITERATION_API_KEY not set." >&2
    exit 1
fi

cmd_status() {
    echo "Abliteration.ai provider status"
    echo "================================"

    local credits
    credits=$(curl -sS --max-time 10 "$API_URL/credits" \
        -H "Authorization: Bearer $ABLITERATION_API_KEY" 2>/dev/null)

    if echo "$credits" | python3 -I -c "
import json, sys
d = json.load(sys.stdin)
total = d['data']['total_credits']
used = d['data']['total_usage']
remain = total - used
print(f'Credits: \${total:.2f} | Used: \${used:.4f} | Remaining: \${remain:.2f}')
" 2>/dev/null; then
        echo "Auth: OK"
    else
        echo "Auth: FAILED"
        echo "$credits"
        exit 1
    fi
}

cmd_models() {
    curl -sS --max-time 10 "$API_URL/models" \
        -H "Authorization: Bearer $ABLITERATION_API_KEY" | \
    python3 -I -c "
import json, sys
r = json.load(sys.stdin)
fmt = '{:<35} {:>8} {:>10} {:>8} {:>8}  {}'
print(fmt.format('MODEL', 'CTX', 'MAX_OUT', 'IN \$/M', 'OUT \$/M', 'FEATURES'))
print('-' * 110)
for m in r['data']:
    p = m['pricing']
    inp = float(p['prompt']) * 1_000_000
    out = float(p['completion']) * 1_000_000
    ctx = str(m['context_length'] // 1000) + 'K'
    maxo = str(m['max_output_length'] // 1000) + 'K'
    feats = ', '.join(m.get('supported_features', []))
    print(fmt.format(m['id'], ctx, maxo, f'\${inp:.0f}', f'\${out:.0f}', feats))
"
}

cmd_test() {
    echo "Smoke test: abliterated-model-large-flash-v2"
    local start end latency
    start=$(date +%s%N)
    local result
    result=$(curl -sS --max-time 30 "$API_URL/chat/completions" \
        -H "Authorization: Bearer $ABLITERATION_API_KEY" \
        -H "Content-Type: application/json" \
        -d '{
            "model": "abliterated-model-large-flash-v2",
            "max_tokens": 256,
            "reasoning_effort": "low",
            "messages": [{"role": "user", "content": "Respond with exactly: ABLITERATION_OK"}]
        }')
    end=$(date +%s%N)
    latency=$(( (end - start) / 1000000 ))

    local content
    content=$(echo "$result" | python3 -I -c "
import json, sys
r = json.load(sys.stdin)
if 'error' in r:
    print('ERROR: ' + r['error'].get('message', 'Unknown'))
else:
    print(r['choices'][0]['message'].get('content', 'NO_CONTENT'))
" 2>/dev/null)

    if echo "$content" | grep -q "ABLITERATION_OK"; then
        echo "Result: PASS (${latency}ms)"
    else
        echo "Result: UNEXPECTED — $content (${latency}ms)"
    fi
}

case "${1:-status}" in
    status) cmd_status ;;
    test)   cmd_test ;;
    models) cmd_models ;;
    *)      echo "Usage: $0 {status|test|models}" >&2; exit 1 ;;
esac
