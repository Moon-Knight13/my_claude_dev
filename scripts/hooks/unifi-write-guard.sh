#!/usr/bin/env bash
# unifi-write-guard.sh — PreToolUse hook for UniFi MCP write operations.
#
# Defense layer 2 (of 3): Claude Code hook enforcement.
# Layer 1: UNIFI_READ_ONLY=true + UNIFI_POLICY_* env vars (MCP-enforced)
# Layer 3: Claude Code's own permission prompt (user sees tool name)
#
# Reads tool info from stdin JSON (Claude Code PreToolUse contract).
# Outputs deny JSON for blocked operations, notifications for allowed ones.
#
# Exit protocol:
#   0 + deny JSON   = blocked
#   0 + no output   = no opinion (allow)
#   2               = block (error / fail-closed)
set -euo pipefail
trap 'exit 2' ERR

# Read tool info from stdin (Claude Code PreToolUse contract)
_input="$(cat)"

_tool_name="$(printf '%s' "$_input" | python3 -I -c '
import sys, json
try:
    data = json.load(sys.stdin)
    print(data.get("tool_name", ""))
except Exception:
    print("")
' 2>/dev/null || true)"

_tool_input="$(printf '%s' "$_input" | python3 -I -c '
import sys, json
try:
    data = json.load(sys.stdin)
    inp = data.get("tool_input", {})
    print(json.dumps(inp) if isinstance(inp, dict) else "")
except Exception:
    print("")
' 2>/dev/null || true)"

[[ -n "$_tool_name" ]] || exit 2

# Read-only tools — pass through silently
case "$_tool_name" in
    *unifi_list_*|*unifi_get_*|*unifi_search_*|*unifi_tool_index*) exit 0 ;;
esac

# Management VLAN protection for firewall rules.
# MGMT is the out-of-band recovery backbone — blocking it bricks remote access.
# Allow rules involving MGMT are fine (that's the point). Only block rules that
# would DROP/REJECT traffic to or through management paths.
_mgmt_blocked=false
_mgmt_reason=""
if [[ "$_tool_name" == *firewall* ]] && [[ -n "$_tool_input" ]]; then
    read -r _mgmt_blocked _mgmt_reason < <(printf '%s' "$_tool_input" | python3 -I -c '
import sys, json
try:
    inp = json.loads(sys.stdin.read())
    text = json.dumps(inp).lower()

    # Detect action type
    action = inp.get("action", inp.get("rule_action", "")).lower()
    is_blocking = action in ("drop", "reject", "block", "deny")
    if not is_blocking:
        for b in ("drop", "reject", "block", "deny"):
            if b in text:
                is_blocking = True
                break

    # Allow rules are always OK — that is the primary use case
    if not is_blocking:
        print("false ok")
        sys.exit(0)

    # Blocking action: check what it targets
    mgmt_names = ["mgmt", "management"]
    dest = json.dumps(inp.get("destination", inp.get("dst", inp.get("dest", "")))).lower()
    src = json.dumps(inp.get("source", inp.get("src", ""))).lower()

    # 1. Wildcard drop (destination=any/all) — catches MGMT as collateral
    wildcard_markers = ["any", "all", "*"]
    if any(w in dest for w in wildcard_markers) or dest in ("\"\"", "\"any\"", "\"all\""):
        print("true wildcard-drop: blocking action with destination=any catches MGMT as collateral")
        sys.exit(0)

    # 2. MGMT named as destination of blocking rule — direct attack on management path
    if any(m in dest for m in mgmt_names):
        print("true mgmt-destination: blocking rule targets management network directly")
        sys.exit(0)

    # 3. MGMT named as source being blocked — prevents MGMT from reaching anything
    if any(m in src for m in mgmt_names):
        print("true mgmt-source: blocking rule blocks traffic FROM management network")
        sys.exit(0)

    # 4. All-networks scope with blocking action (only when scope explicitly set)
    scope_val = inp.get("network", inp.get("networks", inp.get("scope", None)))
    if scope_val is not None and scope_val != "":
        scope_str = json.dumps(scope_val).lower()
        if any(w in scope_str for w in wildcard_markers):
            print("true all-networks: blocking action applies to all networks including MGMT")
            sys.exit(0)

    # Blocking action targeting specific non-MGMT network — legitimate
    print("false ok")
except Exception as e:
    # Parse failure on a firewall tool — fail open (risk classification still applies)
    print("false parse-error")
' 2>/dev/null || echo "false error")
fi

if [[ "$_mgmt_blocked" == "true" ]]; then
    _reason="BLOCKED: $_tool_name — MGMT VLAN protection: $_mgmt_reason. MGMT is the recovery backbone. To create this rule, use UniFi UI directly."
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' \
        "$(printf '%s' "$_reason" | sed 's/"/\\"/g')"
    exit 0
fi

# Classify risk by operation type
_risk="UNKNOWN"
_what=""
_recovery=""
case "$_tool_name" in
    *create_firewall_policy|*create_simple_firewall_policy)
        _risk="MEDIUM"
        _what="Create firewall rule — can restrict or expose network traffic"
        _recovery="Undo: UniFi mobile app → Settings → Firewall & Security → find rule → delete"
        ;;
    *rename_client)
        _risk="LOW"
        _what="Rename client label (cosmetic, no network impact)"
        ;;
    *set_client_ip_settings)
        _risk="MEDIUM"
        _what="Change client IP assignment or local DNS — can cause IP conflicts"
        _recovery="Undo: UniFi mobile app → Clients → find client → reset IP settings"
        ;;
    *set_client_fixed_ap)
        _risk="LOW"
        _what="Pin/unpin wireless client to specific AP"
        ;;
    *update_firewall_policy|*toggle_firewall_policy|*set_firewall_policy_order|*reorder_firewall_policies)
        _risk="MEDIUM"
        _what="Modify/toggle/reorder firewall rule — could break active flows"
        _recovery="Undo: UniFi mobile app → Settings → Firewall & Security → revert change"
        ;;
    *create_qos_rule|*create_simple_qos_rule|*update_qos_rule|*toggle_qos_rule*)
        _risk="LOW"
        _what="QoS rule (traffic shaping, non-breaking)"
        ;;
    # --- HIGH risk: specific patterns BEFORE catch-all globs ---
    *create_network|*update_network)
        _risk="HIGH"
        _what="Create/modify VLAN/network — could isolate devices"
        ;;
    *create_wlan|*update_wlan|*toggle_wlan)
        _risk="HIGH"
        _what="Create/modify WiFi SSID — could drop all wireless clients"
        ;;
    *reboot_device|*toggle_device|*force_provision_device)
        _risk="HIGH"
        _what="Reboot/toggle/reprovision network device — causes downtime"
        ;;
    *set_device_ip_settings)
        _risk="HIGH"
        _what="Change device IP — can brick remote access to device"
        ;;
    *configure_port_mirror|*configure_port_aggregation|*update_switch_stp|*set_jumbo_frames|*power_cycle_port)
        _risk="HIGH"
        _what="Switch/port configuration — can cause network loops or link loss"
        ;;
    *update_gateway_settings|*update_mdns_settings|*update_threat_management_settings)
        _risk="HIGH"
        _what="Gateway-level settings change — affects all traffic"
        ;;
    *set_switch_port_profile|*create_port_profile|*update_port_profile)
        _risk="HIGH"
        _what="Switch port profile change — can disrupt wired connectivity"
        ;;
    *set_outlet_state)
        _risk="HIGH"
        _what="PDU outlet control — can power off equipment"
        ;;
    *update_device_radio|*set_device_outdoor_mode)
        _risk="HIGH"
        _what="Radio/outdoor mode change — affects wireless coverage"
        ;;
    *create_dns_record|*update_dns_record|*create_dynamic_dns|*update_dynamic_dns)
        _risk="HIGH"
        _what="DNS record change — can misdirect traffic"
        ;;
    *create_ap_group|*update_ap_group)
        _risk="HIGH"
        _what="AP group change — can disrupt wireless service"
        ;;
    *create_firewall_zone|*update_firewall_zone|*create_firewall_group|*update_firewall_group)
        _risk="HIGH"
        _what="Firewall zone/group structural change"
        ;;
    # --- HIGH catch-all: delete and forget (destructive) ---
    *delete_*|*forget_*)
        _risk="HIGH"
        _what="Destructive delete operation — data loss, potentially irreversible"
        ;;
    # --- MEDIUM risk ---
    *unblock_client)
        _risk="MEDIUM"
        _what="Unblock client on network"
        _recovery="Undo: UniFi mobile app → Clients → find client → block"
        ;;
    *block_client)
        _risk="MEDIUM"
        _what="Block client from network"
        _recovery="Undo: UniFi mobile app → Clients → find client → unblock"
        ;;
    *adopt_device|*upgrade_device|*rename_device|*locate_device|*set_device_led|*set_site_leds)
        _risk="MEDIUM"
        _what="Device management operation"
        _recovery="Undo: UniFi mobile app → Devices"
        ;;
    *create_port_forward|*create_simple_port_forward|*update_port_forward|*toggle_port_forward)
        _risk="MEDIUM"
        _what="Port forwarding rule — exposes internal service to WAN"
        _recovery="Undo: UniFi mobile app → Settings → Port Forwarding → delete rule"
        ;;
    *create_traffic_route|*create_simple_traffic_route|*update_traffic_route|*toggle_traffic_route)
        _risk="MEDIUM"
        _what="Traffic route change — can misroute traffic"
        _recovery="Undo: UniFi mobile app → Settings → Traffic Routes → revert"
        ;;
    *update_vpn_client_state|*update_vpn_server_state|*update_vpn_server_alternate_address|*update_teleport_settings)
        _risk="MEDIUM"
        _what="VPN state change"
        _recovery="Undo: UniFi mobile app → Settings → VPN"
        ;;
    *update_snmp_settings|*create_backup|*update_autobackup_settings)
        _risk="MEDIUM"
        _what="System management operation"
        _recovery="Undo: UniFi web UI → System settings"
        ;;
    *create_ips_suppression|*create_content_filter|*update_content_filter)
        _risk="MEDIUM"
        _what="Security policy change"
        _recovery="Undo: UniFi mobile app → Settings → Security"
        ;;
    *create_nat_rule|*update_nat_rule|*toggle_nat_rule)
        _risk="MEDIUM"
        _what="NAT rule change — can break port mapping"
        _recovery="Undo: UniFi mobile app → Settings → NAT"
        ;;
    *create_acl_rule|*update_acl_rule|*set_acl_rule_order)
        _risk="MEDIUM"
        _what="MAC ACL change — can block devices at L2"
        _recovery="Undo: UniFi mobile app → Settings → Network"
        ;;
    *create_client_group|*update_client_group|*create_usergroup|*update_usergroup)
        _risk="MEDIUM"
        _what="Client/user group change"
        _recovery="Undo: UniFi mobile app → Clients"
        ;;
    *create_oon_policy|*update_oon_policy|*toggle_oon_policy)
        _risk="MEDIUM"
        _what="Out-of-network policy change"
        _recovery="Undo: UniFi web UI"
        ;;
    *create_route|*update_route)
        _risk="MEDIUM"
        _what="Static route change — can misroute traffic"
        _recovery="Undo: UniFi mobile app → Settings → Routes"
        ;;
    # --- LOW risk ---
    *force_reconnect_client)
        _risk="LOW"
        _what="Force client reconnection"
        ;;
    *unauthorize_guest)
        _risk="LOW"
        _what="Unauthorize guest client"
        ;;
    *authorize_guest)
        _risk="LOW"
        _what="Authorize guest client"
        ;;
    *create_voucher|*revoke_voucher)
        _risk="LOW"
        _what="Hotspot voucher management"
        ;;
    *archive_alarm|*archive_all_alarms)
        _risk="LOW"
        _what="Archive alert notification (cosmetic)"
        ;;
    *trigger_speedtest|*trigger_rf_scan)
        _risk="LOW"
        _what="Diagnostic scan (read-only effect)"
        ;;
    # UNKNOWN — fail closed
    *)
        _risk="UNKNOWN"
        _what="Unclassified UniFi write operation — blocked (fail-closed)"
        ;;
esac

# HIGH + UNKNOWN = hard block
if [[ "$_risk" == "HIGH" || "$_risk" == "UNKNOWN" ]]; then
    _reason="BLOCKED [$_risk]: $_tool_name — $_what. To enable: edit config/unifi-network-mcp.yaml, set UNIFI_POLICY_* env var, and remove this tool from HIGH classification."
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' \
        "$(printf '%s' "$_reason" | sed 's/"/\\"/g')"
    exit 0
fi

# MEDIUM = notification with recovery steps (Claude Code still prompts user)
if [[ "$_risk" == "MEDIUM" ]]; then
    _msg="UniFi WRITE [$_risk]: $_what"
    [[ -n "$_recovery" ]] && _msg="$_msg | Recovery: $_recovery"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","notification":"%s"}}\n' \
        "$(printf '%s' "$_msg" | sed 's/"/\\"/g')"
    exit 0
fi

# LOW = notification with context
_msg="UniFi write [$_risk]: $_what"
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","notification":"%s"}}\n' \
    "$(printf '%s' "$_msg" | sed 's/"/\\"/g')"
exit 0
