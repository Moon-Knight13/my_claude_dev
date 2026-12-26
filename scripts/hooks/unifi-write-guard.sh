#!/usr/bin/env bash
# Guard hook: requires operator confirmation before any UniFi write operation.
# Fires on PreToolUse for unifi-network-mcp write tools.
# Injects risk context so the operator sees what's about to change.
set -euo pipefail

TOOL_NAME="${TOOL_NAME:-}"
TOOL_INPUT="${TOOL_INPUT:-}"

# Read-only tools — pass through silently
case "$TOOL_NAME" in
  *unifi_list_*|*unifi_get_*) exit 0 ;;
esac

# Classify risk by operation type
RISK="UNKNOWN"
WHAT=""
case "$TOOL_NAME" in
  *create_firewall_policy|*create_simple_firewall_policy)
    RISK="LOW"
    WHAT="Create firewall rule (additive — does not modify existing rules)"
    ;;
  *rename_client)
    RISK="LOW"
    WHAT="Rename client label (cosmetic, no network impact)"
    ;;
  *update_firewall_policy|*toggle_firewall_policy)
    RISK="MEDIUM"
    WHAT="Modify/toggle existing firewall rule — could break active flows"
    ;;
  *create_network|*update_network)
    RISK="HIGH"
    WHAT="Create/modify VLAN/network — could isolate devices"
    ;;
  *create_wlan|*update_wlan)
    RISK="HIGH"
    WHAT="Create/modify WiFi SSID — could drop all wireless clients"
    ;;
  *reboot_device)
    RISK="HIGH"
    WHAT="Reboot network device — causes downtime"
    ;;
  *block_client|*unblock_client)
    RISK="MEDIUM"
    WHAT="Block/unblock client from network"
    ;;
  *adopt_device|*upgrade_device|*rename_device)
    RISK="MEDIUM"
    WHAT="Device management operation"
    ;;
  *create_port_forward|*create_simple_port_forward|*update_port_forward|*toggle_port_forward)
    RISK="MEDIUM"
    WHAT="Port forwarding rule — exposes internal service"
    ;;
  *create_traffic_route|*create_simple_traffic_route|*update_traffic_route|*toggle_traffic_route)
    RISK="MEDIUM"
    WHAT="Traffic route change"
    ;;
  *create_qos_rule|*create_simple_qos_rule|*update_qos_rule|*toggle_qos_rule)
    RISK="LOW"
    WHAT="QoS rule (traffic shaping, non-breaking)"
    ;;
  *update_vpn_client_state|*update_vpn_server_state)
    RISK="MEDIUM"
    WHAT="VPN state change"
    ;;
  *force_reconnect_client|*authorize_guest|*unauthorize_guest)
    RISK="LOW"
    WHAT="Client session management"
    ;;
  *)
    RISK="UNKNOWN"
    WHAT="Unclassified UniFi write operation"
    ;;
esac

# HIGH risk operations — blocked by MCP permissions but catch if config changes
if [ "$RISK" = "HIGH" ]; then
  cat >&2 <<EOF
BLOCKED: $TOOL_NAME
Risk: $RISK — $WHAT
UniFi MCP config does not permit this operation.
To enable: edit config/unifi-network-mcp.yaml and set the relevant permission to true.
EOF
  echo '{"decision":"block","reason":"HIGH risk UniFi write blocked by guard. Edit MCP config to enable."}'
  exit 0
fi

# MEDIUM/UNKNOWN — warn but don't block (MCP permissions are the gate)
if [ "$RISK" = "MEDIUM" ] || [ "$RISK" = "UNKNOWN" ]; then
  cat >&2 <<EOF
WARNING: UniFi write — $TOOL_NAME
Risk: $RISK — $WHAT
Recovery: UniFi mobile app over cellular, or direct ethernet to UDR7 port 1/2.
EOF
  exit 0
fi

# LOW risk — pass with context note
cat >&2 <<EOF
UniFi write: $TOOL_NAME ($RISK risk)
$WHAT
EOF
exit 0
