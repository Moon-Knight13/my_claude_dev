#!/usr/bin/env bash
# technique-id-map.sh — maps engagement skill actions to MITRE ATT&CK IDs.
# Sourced by engagement-worker to resolve technique names for tracker_log.

set -euo pipefail

declare -A TECHNIQUE_ID_MAP=(
    # recon
    ["nmap_scan"]="T1046"
    ["dns_enum"]="T1018"
    ["service_enum"]="T1046"
    ["web_app_recon"]="T1595.002"
    ["nuclei_scan"]="T1595.002"

    # initial-access
    ["web_exploit"]="T1190"
    ["phishing"]="T1566.001"
    ["ssh_login"]="T1021.004"
    ["default_creds"]="T1078.001"

    # cred-harvest
    ["cred_spray"]="T1110.003"
    ["cred_dump_lsass"]="T1003.001"
    ["cred_dump_sam"]="T1003.002"
    ["cred_dump_shadow"]="T1003.008"
    ["hashdump"]="T1003"
    ["kerberoast"]="T1558.003"

    # lateral-move
    ["psexec"]="T1021.002"
    ["wmiexec"]="T1047"
    ["evil_winrm"]="T1021.006"
    ["ssh_lateral"]="T1021.004"
    ["smb_lateral"]="T1021.002"

    # discovery
    ["host_enum"]="T1082"
    ["network_enum"]="T1016"
    ["process_enum"]="T1057"
    ["user_enum"]="T1087.001"
    ["domain_enum"]="T1087.002"
    ["file_search"]="T1083"

    # persist-swarm
    ["persist_beacon"]="T1053.005"
    ["persist_service"]="T1543.003"
    ["persist_registry"]="T1547.001"
    ["persist_cron"]="T1053.003"

    # privilege escalation
    ["priv_esc_suid"]="T1548.001"
    ["priv_esc_sudo"]="T1548.003"

    # command execution
    ["cmd_exec_bash"]="T1059.004"
    ["cmd_exec_powershell"]="T1059.001"
    ["cmd_exec_python"]="T1059.006"
)

declare -A TECHNIQUE_NAME_MAP=(
    ["T1046"]="Network Service Discovery"
    ["T1018"]="Remote System Discovery"
    ["T1595.002"]="Active Scanning: Vulnerability Scanning"
    ["T1190"]="Exploit Public-Facing Application"
    ["T1566.001"]="Phishing: Spearphishing Attachment"
    ["T1021.004"]="Remote Services: SSH"
    ["T1078.001"]="Valid Accounts: Default Accounts"
    ["T1110.003"]="Brute Force: Password Spraying"
    ["T1003.001"]="OS Credential Dumping: LSASS Memory"
    ["T1003.002"]="OS Credential Dumping: SAM"
    ["T1003.008"]="OS Credential Dumping: /etc/shadow"
    ["T1003"]="OS Credential Dumping"
    ["T1558.003"]="Steal or Forge Kerberos Tickets: Kerberoasting"
    ["T1021.002"]="Remote Services: SMB/Windows Admin Shares"
    ["T1047"]="Windows Management Instrumentation"
    ["T1021.006"]="Remote Services: Windows Remote Management"
    ["T1082"]="System Information Discovery"
    ["T1016"]="System Network Configuration Discovery"
    ["T1057"]="Process Discovery"
    ["T1087.001"]="Account Discovery: Local Account"
    ["T1087.002"]="Account Discovery: Domain Account"
    ["T1083"]="File and Directory Discovery"
    ["T1053.005"]="Scheduled Task/Job: Scheduled Task"
    ["T1543.003"]="Create or Modify System Process: Windows Service"
    ["T1547.001"]="Boot or Logon Autostart Execution: Registry Run Keys"
    ["T1053.003"]="Scheduled Task/Job: Cron"
    ["T1548.001"]="Abuse Elevation Control Mechanism: Setuid and Setgid"
    ["T1548.003"]="Abuse Elevation Control Mechanism: Sudo and Sudo Caching"
    ["T1059.004"]="Command and Scripting Interpreter: Unix Shell"
    ["T1059.001"]="Command and Scripting Interpreter: PowerShell"
    ["T1059.006"]="Command and Scripting Interpreter: Python"
)

technique_id_lookup() {
    local action="$1"
    echo "${TECHNIQUE_ID_MAP[$action]:-}"
}

technique_name_lookup() {
    local tid="$1"
    echo "${TECHNIQUE_NAME_MAP[$tid]:-$tid}"
}

technique_id_map_validate() {
    local errors=0
    local tid_regex='^T[0-9]{4}(\.[0-9]{3})?$'
    for action in "${!TECHNIQUE_ID_MAP[@]}"; do
        local tid="${TECHNIQUE_ID_MAP[$action]}"
        if ! [[ "$tid" =~ $tid_regex ]]; then
            echo "ERROR: action '$action' has invalid MITRE ID '$tid'" >&2
            ((errors++))
        fi
    done
    return "$errors"
}

technique_id_map_list() {
    printf "%-25s %-14s %s\n" "ACTION" "MITRE_ID" "NAME"
    printf "%s\n" "$(printf '%.0s-' {1..80})"
    for action in $(echo "${!TECHNIQUE_ID_MAP[@]}" | tr ' ' '\n' | sort); do
        local tid="${TECHNIQUE_ID_MAP[$action]}"
        local name="${TECHNIQUE_NAME_MAP[$tid]:-$tid}"
        printf "%-25s %-14s %s\n" "$action" "$tid" "$name"
    done
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-list}" in
        list)     technique_id_map_list ;;
        validate) technique_id_map_validate && echo "All MITRE IDs valid." ;;
        lookup)   technique_id_lookup "${2:?action required}" ;;
        name)     technique_name_lookup "${2:?technique_id required}" ;;
        *)        echo "Usage: technique-id-map.sh [list|validate|lookup <action>|name <T####>]" ;;
    esac
fi
