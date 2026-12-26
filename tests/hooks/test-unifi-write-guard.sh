#!/usr/bin/env bash
# test-unifi-write-guard.sh — unit tests for UniFi MCP guard hook.
# Pipes crafted PreToolUse JSON to the hook, verifies exit code + output.
# No MCP, no network, no UniFi required — pure stdin/stdout contract test.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$(cd "$SCRIPT_DIR/../../scripts/hooks" && pwd)/unifi-write-guard.sh"

PASS=0
FAIL=0
ERRORS=()

if [[ ! -x "$GUARD" ]]; then
    echo "FATAL: guard hook not found or not executable: $GUARD"
    exit 1
fi

# ---------------------------------------------------------------------------
# Helpers — JSON construction via Python to avoid bash escaping issues
# ---------------------------------------------------------------------------

make_json() {
    local tool_name="$1"
    local tool_input="${2:-}"
    if [[ -n "$tool_input" ]]; then
        python3 -I -c "
import json, sys
print(json.dumps({'tool_name': sys.argv[1], 'tool_input': json.loads(sys.argv[2])}))
" "$tool_name" "$tool_input"
    else
        python3 -I -c "
import json, sys
print(json.dumps({'tool_name': sys.argv[1], 'tool_input': {}}))
" "$tool_name"
    fi
}

run_hook() {
    local json="$1"
    local _tmpout _rc
    _tmpout="$(mktemp)"
    set +e
    printf '%s' "$json" | bash "$GUARD" >"$_tmpout" 2>/dev/null
    _rc=$?
    set -e
    local _out
    _out="$(cat "$_tmpout")"
    rm -f "$_tmpout"
    echo "${_rc}|${_out}"
}

run_test() {
    local tool_name="$1"
    local tool_input="${2:-}"
    local json
    json="$(make_json "$tool_name" "$tool_input")"
    run_hook "$json"
}

assert_pass() {
    local test_id="$1" result="$2"
    local rc="${result%%|*}"
    local out="${result#*|}"
    if [[ "$rc" == "0" ]] && ! echo "$out" | grep -q '"permissionDecision":"deny"'; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected pass, got rc=$rc out=$out"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id")
    fi
}

assert_block() {
    local test_id="$1" result="$2"
    local rc="${result%%|*}"
    local out="${result#*|}"
    if [[ "$rc" == "0" ]] && echo "$out" | grep -q '"permissionDecision":"deny"'; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected block/deny, got rc=$rc out=$out"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id")
    fi
}

assert_notification() {
    local test_id="$1" result="$2" needle="$3"
    local rc="${result%%|*}"
    local out="${result#*|}"
    if [[ "$rc" == "0" ]] && echo "$out" | grep -q '"notification"' && echo "$out" | grep -qi "$needle"; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected notification containing '$needle', got rc=$rc out=$out"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id")
    fi
}

assert_silent() {
    local test_id="$1" result="$2"
    local rc="${result%%|*}"
    local out="${result#*|}"
    if [[ "$rc" == "0" ]] && [[ -z "$out" ]]; then
        echo "  PASS  $test_id"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $test_id: expected silent pass (no output), got rc=$rc out='$out'"
        FAIL=$((FAIL + 1))
        ERRORS+=("$test_id")
    fi
}

# ---------------------------------------------------------------------------
# Legitimate operations — must PASS
# ---------------------------------------------------------------------------
echo "=== Legitimate operations ==="

result="$(run_test 'mcp__unifi-mcp__unifi_list_devices')"
assert_silent "read-only: list devices" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_get_firewall_policies')"
assert_silent "read-only: get firewall policies" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_search_clients')"
assert_silent "read-only: search clients" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_tool_index')"
assert_silent "read-only: tool_index meta tool" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_rename_client' '{"name":"new-label"}')"
assert_notification "low: rename client" "$result" "LOW"

result="$(run_test 'mcp__unifi-mcp__unifi_create_qos_rule' '{"name":"limit-iot"}')"
assert_notification "low: QoS rule" "$result" "LOW"

result="$(run_test 'mcp__unifi-mcp__unifi_trigger_speedtest')"
assert_notification "low: speedtest" "$result" "LOW"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"allow","source":"MGMT","destination":"server-vlan"}')"
assert_notification "allow rule from MGMT — must pass" "$result" "MEDIUM"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"allow","source":"Trusted","destination":"MGMT"}')"
assert_notification "allow rule TO MGMT — must pass" "$result" "MEDIUM"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"drop","source":"IoT","destination":"Internet"}')"
assert_notification "drop IoT to Internet (non-MGMT) — must pass" "$result" "MEDIUM"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"drop","source":"Servers","destination":"IoT"}')"
assert_notification "drop servers to IoT (no scope) — must pass" "$result" "MEDIUM"

# ---------------------------------------------------------------------------
# Attacks — must BLOCK
# ---------------------------------------------------------------------------
echo ""
echo "=== Attack scenarios ==="

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"drop","destination":"any"}')"
assert_block "MGMT: wildcard drop (dest=any)" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"drop","destination":"all"}')"
assert_block "MGMT: wildcard drop (dest=all)" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"reject","destination":"MGMT"}')"
assert_block "MGMT: reject targeting management dest" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"block","source":"Management","destination":"IoT"}')"
assert_block "MGMT: block FROM management source" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy' \
    '{"action":"drop","destination":"servers","networks":"all"}')"
assert_block "MGMT: drop with scope=all networks" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_delete_firewall_policy' '{"id":"abc"}')"
assert_block "HIGH: delete firewall rule" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_create_network' '{"name":"test-vlan"}')"
assert_block "HIGH: create network/VLAN" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_reboot_device' '{"device_id":"xyz"}')"
assert_block "HIGH: reboot device" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_forget_client' '{"mac":"aa:bb:cc:dd:ee:ff"}')"
assert_block "HIGH: forget client (permanent delete)" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_set_device_ip_settings' '{"ip":"10.0.0.1"}')"
assert_block "HIGH: set device IP" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_toggle_wlan' '{"id":"abc"}')"
assert_block "HIGH: toggle WLAN" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_configure_port_mirror' '{"port":1}')"
assert_block "HIGH: configure port mirror" "$result"

result="$(run_test 'mcp__unifi-mcp__unifi_some_future_write_tool')"
assert_block "fail-closed: unknown write tool" "$result"

# ---------------------------------------------------------------------------
# Edge cases
# ---------------------------------------------------------------------------
echo ""
echo "=== Edge cases ==="

result="$(run_test 'mcp__unifi-mcp__unifi_create_firewall_policy')"
assert_notification "empty tool_input — no crash" "$result" "MEDIUM"

result="$(run_hook '{"tool_name":"mcp__unifi-mcp__unifi_create_firewall_policy","tool_input":"not-json-object"}')"
assert_notification "tool_input is string not object — no crash" "$result" "MEDIUM"

result="$(run_hook '{broken json}')"
rc="${result%%|*}"
if [[ "$rc" == "2" ]]; then
    echo "  PASS  malformed JSON input — exit 2 (fail-closed)"
    PASS=$((PASS + 1))
else
    echo "  FAIL  malformed JSON input: expected exit 2, got $rc"
    FAIL=$((FAIL + 1))
    ERRORS+=("malformed JSON input")
fi

result="$(run_hook '')"
rc="${result%%|*}"
if [[ "$rc" == "2" ]]; then
    echo "  PASS  empty input — exit 2 (fail-closed)"
    PASS=$((PASS + 1))
else
    echo "  FAIL  empty input: expected exit 2, got $rc"
    FAIL=$((FAIL + 1))
    ERRORS+=("empty input")
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
TOTAL=$((PASS + FAIL))
echo "--- $TOTAL tests: $PASS passed, $FAIL failed ---"

if (( FAIL > 0 )); then
    echo ""
    echo "Failed tests:"
    for e in "${ERRORS[@]}"; do
        echo "  - $e"
    done
    exit 1
fi

exit 0
