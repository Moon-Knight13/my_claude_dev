# MITRE ATT&CK Coverage Matrix

> Generated: 2026-12-22T23:24:29Z
> Covered techniques: 27 | Benchmark techniques: 72 | Coverage: 37.5%
> Gap techniques: 45

## Coverage Summary

This report maps MITRE ATT&CK technique references found across skill files
(`.claude/skills/`) and documentation (`docs/`). Coverage includes both
explicit technique IDs (T####.###) and technique name references mapped to
their ATT&CK identifiers.

## Covered Techniques

| Technique ID | Name | Sources |
|-------------|------|---------|
| T1003 | OS Credential Dumping | .claude/skills/cred-harvest/SKILL.mini.md, .claude/skills/cred-harvest/SKILL.md, .claude/skills/engagement-worker/SKILL.md, .claude/skills/lolbins/SKILL.md, .claude/skills/engagement-state/SKILL.md, docs/design/command-queue-preview.md, docs/references/blue-team-detection-matrix.md |
| T1003.001 | LSASS Memory | .claude/skills/cred-harvest/SKILL.mini.md, .claude/skills/cred-harvest/SKILL.md, .claude/skills/initial-access/SKILL.md, .claude/skills/technique-scoring/SKILL.md, .claude/skills/discovery/SKILL.mini.md, .claude/skills/discovery/SKILL.md, .claude/skills/engagement-state/SKILL.md, .claude/skills/note-search/SKILL.md, docs/references/blue-team-detection-matrix.md |
| T1003.002 | Security Account Manager | .claude/skills/cred-harvest/SKILL.md |
| T1003.003 | NTDS | .claude/skills/discovery/SKILL.md |
| T1003.004 | LSA Secrets | .claude/skills/cred-harvest/SKILL.mini.md, .claude/skills/cred-harvest/SKILL.md |
| T1021.001 | Remote Desktop Protocol | .claude/skills/cred-harvest/SKILL.md, .claude/skills/initial-access/SKILL.mini.md, .claude/skills/initial-access/SKILL.md, .claude/skills/web-app-recon/SKILL.md, .claude/skills/engagement-state/SKILL.mini.md, .claude/skills/kali-bootstrap/SKILL.md, .claude/skills/engagement-orchestration/SKILL.md, .claude/skills/lateral-move/SKILL.md, docs/design/guacamole-engagement-integration.md, docs/PROJECT.md, docs/drafts/rdp-fronting-feasibility.md, docs/planning/prd-v2.md, docs/planning/prd-v2-review.md, docs/references/tuoni-c2-reference.md |
| T1021.002 | SMB/Windows Admin Shares | .claude/skills/cred-harvest/SKILL.md, .claude/skills/initial-access/SKILL.mini.md, .claude/skills/initial-access/SKILL.md, .claude/skills/persist-swarm/SKILL.md, .claude/skills/kali-bootstrap/SKILL.md, .claude/skills/lateral-move/SKILL.md, docs/design/guacamole-engagement-integration.md, docs/planning/new-mcp-integration-map.md, docs/references/tuoni-c2-reference.md |
| T1047 | Windows Management Instrumentation | .claude/skills/cred-harvest/SKILL.mini.md, .claude/skills/cred-harvest/SKILL.md, .claude/skills/initial-access/SKILL.mini.md, .claude/skills/initial-access/SKILL.md, .claude/skills/discovery/SKILL.md, .claude/skills/persist-swarm/SKILL.md, .claude/skills/ai-indicator-cleanup/SKILL.md, .claude/skills/kali-bootstrap/SKILL.md, .claude/skills/lateral-move/SKILL.md, .claude/skills/pre-engagement-cache/SKILL.md, docs/research/deployment-target-inventory.md, docs/planning/prd-v2.md, docs/references/tuoni-c2-reference.md |
| T1053.003 | Cron | .claude/skills/initial-access/SKILL.md, .claude/skills/discovery/SKILL.md, .claude/skills/persist-swarm/SKILL.md, .claude/skills/ai-indicator-cleanup/SKILL.md, .claude/skills/web-app-exploit/SKILL.md, .claude/skills/lateral-move/SKILL.md, docs/superpowers/plans/2026-11-05-t3-code-phase0-validation.md, docs/planning/t3-code-integration-spec.md, docs/references/blue-team-detection-matrix.md, docs/references/t3-code-reference.md |
| T1053.005 | Scheduled Task | .claude/skills/cred-harvest/SKILL.md, .claude/skills/initial-access/SKILL.md, .claude/skills/discovery/SKILL.md, .claude/skills/persist-swarm/SKILL.md, .claude/skills/ai-indicator-cleanup/SKILL.md, .claude/skills/plugin-audit/SKILL.md, .claude/skills/lateral-move/SKILL.md, docs/SAFETY_GATES.md, docs/PROJECT.md, docs/planning/t3-code-integration-spec.md, docs/references/blue-team-detection-matrix.md, docs/references/t3-code-reference.md |
| T1055 | Process Injection | .claude/skills/engagement-worker/SKILL.md, docs/references/blue-team-detection-matrix.md |
| T1059 | Command and Scripting Interpreter | .claude/skills/ai-indicator-cleanup/SKILL.md, .claude/skills/web-app-exploit/SKILL.mini.md, .claude/skills/web-app-exploit/SKILL.md, docs/research/abliteration-ai-evaluation.md, docs/research/abliteration-test-plan.md, docs/eval/technique-tracker.md |
| T1059.001 | PowerShell | .claude/skills/cred-harvest/SKILL.md, .claude/skills/engagement-worker/SKILL.md, .claude/skills/initial-access/SKILL.md, .claude/skills/discovery/SKILL.md, .claude/skills/ai-indicator-cleanup/SKILL.md, docs/research/abliteration-test-plan.md, docs/eval/technique-tracker.md, docs/references/blue-team-detection-matrix.md, docs/references/tuoni-c2-reference.md |
| T1059.003 | Windows Command Shell | .claude/skills/initial-access/SKILL.md, docs/references/tuoni-c2-reference.md |
| T1068 | Exploitation for Privilege Escalation | .claude/skills/cred-harvest/SKILL.mini.md, .claude/skills/cred-harvest/SKILL.md |
| T1069 | Permission Groups Discovery | docs/planning/new-mcp-integration-map.md |
| T1087 | Account Discovery | docs/planning/new-mcp-integration-map.md |
| T1087.002 | Domain Account | .claude/skills/cred-harvest/SKILL.mini.md, .claude/skills/cred-harvest/SKILL.md, .claude/skills/initial-access/SKILL.md, .claude/skills/discovery/SKILL.md, .claude/skills/recon/SKILL.mini.md, .claude/skills/recon/SKILL.md, .claude/skills/kali-bootstrap/SKILL.md, .claude/skills/engagement-orchestration/SKILL.mini.md, .claude/skills/engagement-orchestration/SKILL.md, .claude/skills/lateral-move/SKILL.md, .claude/skills/spoke-health/SKILL.md, docs/design/harness-index.md, docs/PROJECT.md, docs/research/secrets-management.md, docs/KALI_BOOTSTRAP.md, docs/planning/red-stack-review.md, docs/planning/new-mcp-integration-map.md, docs/TEMPLATE_GUIDE.md, docs/MCP_ENV_MAP.md, docs/FAILOVER_RUNBOOK.md |
| T1482 | Domain Trust Discovery | docs/planning/new-mcp-integration-map.md |
| T1484.001 | Group Policy Modification | .claude/skills/opsec-cred-spray/SKILL.md, docs/references/t3-code-reference.md |
| T1505.003 | Web Shell | .claude/skills/web-app-exploit/SKILL.md |
| T1543.003 | Windows Service | .claude/skills/ai-indicator-cleanup/SKILL.md |
| T1547.001 | Registry Run Keys / Startup Folder | .claude/skills/initial-access/SKILL.md, .claude/skills/persist-swarm/SKILL.md, .claude/skills/ai-indicator-cleanup/SKILL.md |
| T1550.002 | Pass the Hash | .claude/skills/cred-harvest/SKILL.md, .claude/skills/engagement-orchestration/SKILL.md |
| T1558.003 | Kerberoasting | .claude/skills/cred-harvest/SKILL.mini.md, .claude/skills/cred-harvest/SKILL.md, .claude/skills/initial-access/SKILL.md, .claude/skills/recon/SKILL.md, .claude/skills/engagement-orchestration/SKILL.md, .claude/skills/lateral-move/SKILL.md, .claude/skills/note-search/SKILL.md, docs/research/abliteration-test-plan.md |
| T1569.002 | Service Execution | .claude/skills/initial-access/SKILL.mini.md, .claude/skills/initial-access/SKILL.md, .claude/skills/kali-bootstrap/SKILL.md, .claude/skills/engagement-orchestration/SKILL.md, docs/references/tuoni-c2-reference.md |
| T1574.001 | DLL Search Order Hijacking | .claude/skills/lolbins/SKILL.md |

## Top Gap Techniques

Techniques commonly encountered in real-world engagements but not yet
referenced in skills or documentation. Prioritized by prevalence in
adversary tradecraft.

| # | Technique ID | Name | Priority |
|---|-------------|------|----------|
| 1 | T1003.006 | DCSync | High |
| 2 | T1007 | System Service Discovery | High |
| 3 | T1012 | Query Registry | High |
| 4 | T1016 | System Network Configuration Discovery | Medium |
| 5 | T1018 | Remote System Discovery | Medium |
| 6 | T1027 | Obfuscated Files or Information | Medium |
| 7 | T1033 | System Owner/User Discovery | Medium |
| 8 | T1036.005 | Match Legitimate Name or Location | Low |
| 9 | T1041 | Exfiltration Over C2 Channel | Low |
| 10 | T1046 | Network Service Discovery | Low |

*Showing top 10 of 45 gap techniques. Run `scripts/eval/mitre-coverage.sh json` for full list.*

## All Gap Techniques

| Technique ID | Name |
|-------------|------|
| T1003.006 | DCSync |
| T1007 | System Service Discovery |
| T1012 | Query Registry |
| T1016 | System Network Configuration Discovery |
| T1018 | Remote System Discovery |
| T1027 | Obfuscated Files or Information |
| T1033 | System Owner/User Discovery |
| T1036.005 | Match Legitimate Name or Location |
| T1041 | Exfiltration Over C2 Channel |
| T1046 | Network Service Discovery |
| T1049 | System Network Connections Discovery |
| T1057 | Process Discovery |
| T1070.004 | File Deletion |
| T1071.001 | Web Protocols |
| T1078 | Valid Accounts |
| T1078.002 | Domain Accounts |
| T1082 | System Information Discovery |
| T1083 | File and Directory Discovery |
| T1105 | Ingress Tool Transfer |
| T1112 | Modify Registry |
| T1134.001 | Token Impersonation/Theft |
| T1140 | Deobfuscate/Decode Files |
| T1190 | Exploit Public-Facing Application |
| T1218.005 | Mshta |
| T1218.011 | Rundll32 |
| T1486 | Data Encrypted for Impact |
| T1497.001 | System Checks |
| T1498 | Network Denial of Service |
| T1548.002 | Bypass User Account Control |
| T1550.003 | Pass the Ticket |
| T1555 | Credentials from Password Stores |
| T1555.003 | Credentials from Web Browsers |
| T1558.001 | Golden Ticket |
| T1558.002 | Silver Ticket |
| T1560.001 | Archive via Utility |
| T1562.001 | Disable or Modify Tools |
| T1564.001 | Hidden Files and Directories |
| T1566.001 | Spearphishing Attachment |
| T1570 | Lateral Tool Transfer |
| T1572 | Protocol Tunneling |
| T1573.002 | Asymmetric Cryptography |
| T1583.001 | Domains |
| T1588.002 | Tool |
| T1595.002 | Vulnerability Scanning |
| T1598.003 | Spearphishing Link |

---

*Generated by `scripts/eval/mitre-coverage.sh`. Re-run to update after adding technique references to skills.*
