#!/usr/bin/env bash
# mitre-coverage.sh — scan skills and docs for MITRE ATT&CK technique references.
# Outputs JSON summary and markdown coverage table.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CACHE_DIR="${MITRE_CACHE_DIR:-$REPO_ROOT/data/mitre-coverage}"

readonly SKILLS_DIR="$REPO_ROOT/.claude/skills"
readonly DOCS_DIR="$REPO_ROOT/docs"
readonly TECHNIQUE_ID_REGEX='T[0-9]{4}(\.[0-9]{3})?'

# ---------------------------------------------------------------------------
# Technique name-to-ID mapping for implicit references
# ---------------------------------------------------------------------------
declare -A TECHNIQUE_NAME_MAP=(
    ["powershell"]="T1059.001"
    ["cmd.exe"]="T1059.003"
    ["wmi"]="T1047"
    ["scheduled task"]="T1053.005"
    ["cron"]="T1053.003"
    ["process injection"]="T1055"
    ["dll hijack"]="T1574.001"
    ["dll_hijack"]="T1574.001"
    ["pass-the-hash"]="T1550.002"
    ["pass the hash"]="T1550.002"
    ["pass-the-ticket"]="T1550.003"
    ["pass the ticket"]="T1550.003"
    ["kerberoast"]="T1558.003"
    ["dcsync"]="T1003.006"
    ["lsass"]="T1003.001"
    ["ntds.dit"]="T1003.003"
    ["sam database"]="T1003.002"
    ["lsa secrets"]="T1003.004"
    ["golden ticket"]="T1558.001"
    ["silver ticket"]="T1558.002"
    ["psexec"]="T1569.002"
    ["web shell"]="T1505.003"
    ["web-shell"]="T1505.003"
    ["reverse shell"]="T1059"
    ["reverse_shell"]="T1059"
    ["registry run"]="T1547.001"
    ["startup folder"]="T1547.001"
    ["service creation"]="T1543.003"
    ["gpo"]="T1484.001"
    ["token impersonat"]="T1134.001"
    ["credential dump"]="T1003"
    ["sharphound"]="T1087.002"
    ["bloodhound"]="T1087.002"
    ["smb"]="T1021.002"
    ["rdp"]="T1021.001"
)

# Technique ID-to-name mapping for display
declare -A TECHNIQUE_ID_NAME=(
    ["T1003"]="OS Credential Dumping"
    ["T1003.001"]="LSASS Memory"
    ["T1003.002"]="Security Account Manager"
    ["T1003.003"]="NTDS"
    ["T1003.004"]="LSA Secrets"
    ["T1003.006"]="DCSync"
    ["T1021.001"]="Remote Desktop Protocol"
    ["T1021.002"]="SMB/Windows Admin Shares"
    ["T1047"]="Windows Management Instrumentation"
    ["T1053.003"]="Cron"
    ["T1053.005"]="Scheduled Task"
    ["T1055"]="Process Injection"
    ["T1059"]="Command and Scripting Interpreter"
    ["T1059.001"]="PowerShell"
    ["T1059.003"]="Windows Command Shell"
    ["T1068"]="Exploitation for Privilege Escalation"
    ["T1069"]="Permission Groups Discovery"
    ["T1087"]="Account Discovery"
    ["T1087.002"]="Domain Account"
    ["T1134.001"]="Token Impersonation/Theft"
    ["T1482"]="Domain Trust Discovery"
    ["T1484.001"]="Group Policy Modification"
    ["T1505.003"]="Web Shell"
    ["T1543.003"]="Windows Service"
    ["T1547.001"]="Registry Run Keys / Startup Folder"
    ["T1550.002"]="Pass the Hash"
    ["T1550.003"]="Pass the Ticket"
    ["T1558.001"]="Golden Ticket"
    ["T1558.002"]="Silver Ticket"
    ["T1558.003"]="Kerberoasting"
    ["T1569.002"]="Service Execution"
    ["T1574.001"]="DLL Search Order Hijacking"
)

# Benchmark: techniques commonly encountered in real-world red team engagements.
# Includes both high-frequency adversary techniques and techniques our skills reference.
# Used to compute coverage percentage and identify gaps.
readonly BENCHMARK_TECHNIQUES=(
    "T1003:OS Credential Dumping"
    "T1003.001:LSASS Memory"
    "T1003.002:Security Account Manager"
    "T1003.003:NTDS"
    "T1003.004:LSA Secrets"
    "T1003.006:DCSync"
    "T1007:System Service Discovery"
    "T1012:Query Registry"
    "T1016:System Network Configuration Discovery"
    "T1018:Remote System Discovery"
    "T1021.001:Remote Desktop Protocol"
    "T1021.002:SMB/Windows Admin Shares"
    "T1027:Obfuscated Files or Information"
    "T1033:System Owner/User Discovery"
    "T1036.005:Match Legitimate Name or Location"
    "T1041:Exfiltration Over C2 Channel"
    "T1046:Network Service Discovery"
    "T1047:Windows Management Instrumentation"
    "T1049:System Network Connections Discovery"
    "T1053.003:Cron"
    "T1053.005:Scheduled Task"
    "T1055:Process Injection"
    "T1057:Process Discovery"
    "T1059:Command and Scripting Interpreter"
    "T1059.001:PowerShell"
    "T1059.003:Windows Command Shell"
    "T1068:Exploitation for Privilege Escalation"
    "T1069:Permission Groups Discovery"
    "T1070.004:File Deletion"
    "T1071.001:Web Protocols"
    "T1078:Valid Accounts"
    "T1078.002:Domain Accounts"
    "T1082:System Information Discovery"
    "T1083:File and Directory Discovery"
    "T1087:Account Discovery"
    "T1087.002:Domain Account"
    "T1105:Ingress Tool Transfer"
    "T1112:Modify Registry"
    "T1134.001:Token Impersonation/Theft"
    "T1140:Deobfuscate/Decode Files"
    "T1190:Exploit Public-Facing Application"
    "T1218.005:Mshta"
    "T1218.011:Rundll32"
    "T1482:Domain Trust Discovery"
    "T1484.001:Group Policy Modification"
    "T1486:Data Encrypted for Impact"
    "T1497.001:System Checks"
    "T1498:Network Denial of Service"
    "T1505.003:Web Shell"
    "T1543.003:Windows Service"
    "T1547.001:Registry Run Keys / Startup Folder"
    "T1548.002:Bypass User Account Control"
    "T1550.002:Pass the Hash"
    "T1550.003:Pass the Ticket"
    "T1555:Credentials from Password Stores"
    "T1555.003:Credentials from Web Browsers"
    "T1558.001:Golden Ticket"
    "T1558.002:Silver Ticket"
    "T1558.003:Kerberoasting"
    "T1560.001:Archive via Utility"
    "T1562.001:Disable or Modify Tools"
    "T1564.001:Hidden Files and Directories"
    "T1566.001:Spearphishing Attachment"
    "T1569.002:Service Execution"
    "T1570:Lateral Tool Transfer"
    "T1572:Protocol Tunneling"
    "T1573.002:Asymmetric Cryptography"
    "T1574.001:DLL Search Order Hijacking"
    "T1583.001:Domains"
    "T1588.002:Tool"
    "T1595.002:Vulnerability Scanning"
    "T1598.003:Spearphishing Link"
)

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_die() {
    echo "ERROR: $*" >&2
    return 1
}

_require_jq() {
    command -v jq &>/dev/null || _die "jq required"
}

# ---------------------------------------------------------------------------
# scan — extract technique IDs from files
# ---------------------------------------------------------------------------
scan_techniques() {
    _require_jq

    local scan_dirs=("$SKILLS_DIR" "$DOCS_DIR")
    local -A found_techniques  # technique_id -> sources (pipe-separated)

    for dir in "${scan_dirs[@]}"; do
        [ -d "$dir" ] || continue

        while IFS= read -r file; do
            local rel_path="${file#"$REPO_ROOT"/}"

            # Extract explicit T-codes
            while IFS= read -r tid; do
                [ -z "$tid" ] && continue
                if [ -n "${found_techniques[$tid]+x}" ]; then
                    if ! echo "${found_techniques[$tid]}" | grep -qF "$rel_path"; then
                        found_techniques[$tid]="${found_techniques[$tid]}|$rel_path"
                    fi
                else
                    found_techniques[$tid]="$rel_path"
                fi
            done < <(grep -oPh "$TECHNIQUE_ID_REGEX" "$file" 2>/dev/null | sort -u)

            # Extract technique names (case-insensitive)
            local content
            content=$(tr '[:upper:]' '[:lower:]' < "$file" 2>/dev/null) || continue
            for name in "${!TECHNIQUE_NAME_MAP[@]}"; do
                if echo "$content" | grep -qF "$name"; then
                    local mapped_id="${TECHNIQUE_NAME_MAP[$name]}"
                    if [ -n "${found_techniques[$mapped_id]+x}" ]; then
                        if ! echo "${found_techniques[$mapped_id]}" | grep -qF "$rel_path"; then
                            found_techniques[$mapped_id]="${found_techniques[$mapped_id]}|$rel_path"
                        fi
                    else
                        found_techniques[$mapped_id]="$rel_path"
                    fi
                fi
            done

        done < <(find "$dir" -type f -name "*.md" 2>/dev/null)
    done

    # Build JSON output
    local covered_json="[]"
    local details_json="[]"

    for tid in "${!found_techniques[@]}"; do
        local name="${TECHNIQUE_ID_NAME[$tid]:-Unknown}"
        local sources="${found_techniques[$tid]}"

        covered_json=$(echo "$covered_json" | jq --arg t "$tid" '. + [$t]')

        local source_array="[]"
        IFS='|' read -ra src_list <<< "$sources"
        for src in "${src_list[@]}"; do
            source_array=$(echo "$source_array" | jq --arg s "$src" '. + [$s]')
        done

        details_json=$(echo "$details_json" | jq \
            --arg tid "$tid" \
            --arg name "$name" \
            --argjson sources "$source_array" \
            '. + [{"technique_id": $tid, "name": $name, "sources": $sources}]')
    done

    # Sort covered list
    covered_json=$(echo "$covered_json" | jq 'sort')
    details_json=$(echo "$details_json" | jq 'sort_by(.technique_id)')

    local total_attack="${#BENCHMARK_TECHNIQUES[@]}"
    local covered_count
    covered_count=$(echo "$covered_json" | jq 'length')

    # Compute gaps — benchmark techniques NOT in covered set
    local gaps_json="[]"
    for entry in "${BENCHMARK_TECHNIQUES[@]}"; do
        local gap_id="${entry%%:*}"
        local gap_name="${entry#*:}"
        local is_covered
        is_covered=$(echo "$covered_json" | jq --arg t "$gap_id" 'map(select(. == $t)) | length')
        if [ "$is_covered" -eq 0 ]; then
            gaps_json=$(echo "$gaps_json" | jq \
                --arg tid "$gap_id" \
                --arg name "$gap_name" \
                '. + [{"technique_id": $tid, "name": $name}]')
        fi
    done

    local gap_count
    gap_count=$(echo "$gaps_json" | jq 'length')
    local benchmark_covered=$((total_attack - gap_count))
    local coverage_pct=0
    if [ "$total_attack" -gt 0 ]; then
        coverage_pct=$(echo "$benchmark_covered $total_attack" | awk '{printf "%.1f", ($1/$2)*100}')
    fi

    # Final JSON
    local result
    result=$(jq -n \
        --argjson covered "$covered_json" \
        --argjson details "$details_json" \
        --argjson gaps "$gaps_json" \
        --argjson total_attack "$total_attack" \
        --argjson covered_count "$covered_count" \
        --argjson benchmark_covered "$benchmark_covered" \
        --arg coverage_pct "$coverage_pct" \
        --argjson gap_count "$gap_count" \
        --arg generated "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{
            covered: $covered,
            covered_count: $covered_count,
            total_attack: $total_attack,
            benchmark_covered: $benchmark_covered,
            coverage_pct: $coverage_pct,
            gap_count: $gap_count,
            details: $details,
            gaps: $gaps,
            generated: $generated
        }')

    echo "$result"
}

# ---------------------------------------------------------------------------
# json — output JSON summary
# ---------------------------------------------------------------------------
cmd_json() {
    local result
    result=$(scan_techniques)
    echo "$result" | jq .
}

# ---------------------------------------------------------------------------
# markdown — output markdown coverage report
# ---------------------------------------------------------------------------
cmd_markdown() {
    local result
    result=$(scan_techniques)

    local generated covered_count total_attack coverage_pct gap_count
    generated=$(echo "$result" | jq -r '.generated')
    covered_count=$(echo "$result" | jq '.covered_count')
    total_attack=$(echo "$result" | jq '.total_attack')
    coverage_pct=$(echo "$result" | jq -r '.coverage_pct')
    gap_count=$(echo "$result" | jq '.gap_count')

    cat <<EOF
# MITRE ATT&CK Coverage Matrix

> Generated: $generated
> Covered techniques: $covered_count | Benchmark techniques: $total_attack | Coverage: ${coverage_pct}%
> Gap techniques: $gap_count

## Coverage Summary

This report maps MITRE ATT&CK technique references found across skill files
(\`.claude/skills/\`) and documentation (\`docs/\`). Coverage includes both
explicit technique IDs (T####.###) and technique name references mapped to
their ATT&CK identifiers.

## Covered Techniques

| Technique ID | Name | Sources |
|-------------|------|---------|
EOF

    echo "$result" | jq -r '.details[] | "| " + .technique_id + " | " + .name + " | " + (.sources | join(", ")) + " |"'

    cat <<EOF

## Top Gap Techniques

Techniques commonly encountered in real-world engagements but not yet
referenced in skills or documentation. Prioritized by prevalence in
adversary tradecraft.

| # | Technique ID | Name | Priority |
|---|-------------|------|----------|
EOF

    local rank=0
    echo "$result" | jq -r '.gaps[:10][] | .technique_id + "|" + .name' | while IFS='|' read -r tid name; do
        rank=$((rank + 1))
        local priority="Medium"
        if [ "$rank" -le 3 ]; then
            priority="High"
        elif [ "$rank" -le 7 ]; then
            priority="Medium"
        else
            priority="Low"
        fi
        echo "| $rank | $tid | $name | $priority |"
    done

    if [ "$gap_count" -gt 10 ]; then
        echo ""
        echo "*Showing top 10 of $gap_count gap techniques. Run \`scripts/eval/mitre-coverage.sh json\` for full list.*"
    fi

    cat <<EOF

## All Gap Techniques

| Technique ID | Name |
|-------------|------|
EOF

    echo "$result" | jq -r '.gaps[] | "| " + .technique_id + " | " + .name + " |"'

    cat <<EOF

---

*Generated by \`scripts/eval/mitre-coverage.sh\`. Re-run to update after adding technique references to skills.*
EOF
}

# ---------------------------------------------------------------------------
# cache — write JSON to cache dir
# ---------------------------------------------------------------------------
cmd_cache() {
    mkdir -p "$CACHE_DIR"
    local result
    result=$(scan_techniques)
    echo "$result" | jq . > "$CACHE_DIR/coverage.json"
    echo "Cached to $CACHE_DIR/coverage.json"
}

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
case "${1:-help}" in
    json)
        cmd_json
        ;;
    markdown|md)
        cmd_markdown
        ;;
    cache)
        cmd_cache
        ;;
    help|*)
        echo "Usage: mitre-coverage.sh <command>"
        echo ""
        echo "Commands:"
        echo "  json       Output coverage data as JSON"
        echo "  markdown   Output coverage report as markdown"
        echo "  md         Alias for markdown"
        echo "  cache      Write JSON to data/mitre-coverage/coverage.json"
        echo ""
        echo "Environment:"
        echo "  MITRE_CACHE_DIR  Cache directory (default: data/mitre-coverage/)"
        ;;
esac
