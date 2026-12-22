# Blue Team Product Detection Matrix

Operational reference for identifying and adapting to defensive security products
encountered during engagements. Cross-referenced by recon, discovery, and
engagement-worker skills.

**Source:** Public vendor documentation, threat reports, detection engineering
publications. No proprietary or NDA content.

**Maintenance:** Update when new products are encountered or vendor capabilities
change. Each row must cite a public source.

---

## Quick Reference — Detection Matrix

| Product | Vendor | Detection Method | Response Speed | Auto-Response? | OPSEC Implications | Counter-Strategy |
|---------|--------|-----------------|---------------|----------------|-------------------|-----------------|
| SentinelOne (Purple AI) | SentinelOne | Behavioral AI + kernel-level telemetry, closed-loop autonomous triage | Sub-second detection, <60s containment | **Yes** — auto-isolate host, auto-kill process, auto-rollback changes | Highest risk. Any behavioral anomaly triggers immediate response. File-based and fileless attacks both covered. | Slow tempo (3x beacon interval). No process injection. LOLBins with high OPSEC scores only. Minimize file writes. Prefer memory-resident operations. |
| CrowdStrike Falcon (Charlotte AI) | CrowdStrike | Cloud-native kernel sensor, behavioral IOAs, real-time narrative generation | 1-5 min detection, analyst-gated response (unless Falcon Complete) | **Partial** — detection is real-time; containment requires analyst action unless Falcon Complete/OverWatch active | Known behavioral indicators well-cataloged. Cloud-side ML correlates across fleet. User-mode hooks monitored. | Increase Tuoni jitter to 50%+. Avoid known Falcon IOA patterns (credential dumping signatures, named pipe impersonation). Stagger enumeration commands. |
| Microsoft Defender for Endpoint + Copilot for Security | Microsoft | AMSI integration, ETW tracing, M365 cross-product correlation, Copilot natural-language triage | 5-15 min alert generation, response time varies by SOC maturity | **Partial** — auto-investigation chains, but remediation typically analyst-approved. Auto-disruption available for ransomware patterns. | M365 correlation is the main threat: email + endpoint + identity signals combined. AMSI scans all PowerShell, .NET, VBS, JS. | Avoid PowerShell entirely. Use compiled binaries. Minimize M365 identity interaction. If Entra ID detected, assume identity correlation active. |
| Elastic Security (AI Assistant + Attack Discovery) | Elastic | Rule-based + ML anomaly detection, AI Assistant for analyst acceleration, Attack Discovery for automated triage | 5-30 min depending on rule/ML pipeline latency | **No** — detection and triage only. Analyst must act on findings. No native auto-containment. | Lower immediate risk than autonomous products. ML models detect statistical anomalies over time — sustained activity more dangerous than bursts. | Standard tempo acceptable. Burst operations safe if infrequent. Avoid sustained C2 patterns that ML baselines detect. Vary beacon timing. |
| Tines (SOAR) | Tines | Playbook-driven automation consuming alerts from EDR/SIEM. No native detection — acts on other products' alerts. | Seconds after alert ingestion (depends on upstream product) | **Yes** — auto-remediation playbooks: isolate host, disable account, block IP, revoke sessions | Compresses the response timeline. Any detection from upstream product triggers automated remediation chain. | Compress harvest-to-persist timeline. Establish persistence BEFORE enumeration triggers alerts. Assume any detection = immediate containment. |
| Splunk SOAR (Phantom) | Splunk | Playbook automation consuming Splunk ES alerts and third-party feeds. Orchestrates response across dozens of integrations. | Seconds after alert correlation in Splunk ES | **Yes** — automated playbooks for containment, enrichment, notification. Can auto-isolate via EDR API, block at firewall, disable accounts. | Similar to Tines: response automation means any detection escalates fast. Splunk ES correlation rules are the trigger — bypass detection to bypass SOAR. | Avoid patterns that match Splunk ES correlation rules (threshold-based: N events in T minutes). Space enumeration. Rotate source processes. |
| Carbon Black (VMware/Broadcom) | Broadcom | Behavioral analysis via continuous recording, process tree tracking, reputation scoring | 1-5 min for behavioral alerts, analyst-driven response | **No** — detection-focused. Containment requires analyst action or integration with SOAR. Watchlists can auto-ban known-bad hashes. | Full process tree visibility. Every process start, network connection, file write recorded. Hash-based reputation checks on binaries. | Never drop binaries to disk — use in-memory execution. LOLBins preferred. Avoid processes with low reputation scores. Living-off-the-land chains. |
| Sophos Intercept X | Sophos | ML-based pre-execution detection, CryptoGuard (anti-ransomware), exploit prevention (ROP/heap spray), Deep Learning engine | Sub-second for known patterns, 1-5 min for behavioral | **Partial** — auto-blocks malicious files/exploits pre-execution. Containment (isolate) is admin-triggered via Sophos Central. | Pre-execution ML catches novel binaries before they run. Exploit prevention blocks common memory corruption techniques. | Avoid dropping novel executables. Use signed/trusted binaries (LOLBins). No memory corruption exploits. Web-based initial access preferred over binary payloads. |
| Palo Alto Cortex XDR | Palo Alto | Endpoint + network + cloud sensor fusion, behavioral analytics, Cortex XSIAM ML | 1-5 min for correlated incidents | **Partial** — auto-investigation and suggested remediation. Auto-containment available but typically admin-enabled. | Network + endpoint correlation. If firewall is also Palo Alto, full kill-chain visibility from network to endpoint. | If PAN firewall detected alongside XDR, assume full network visibility. Encrypt C2 traffic. Vary destination IPs. Avoid triggering network signatures simultaneously with endpoint alerts. |

## Product Fingerprinting — Process and Service Indicators

### Windows Indicators

| Product | Process Names | Service Names | Registry Keys |
|---------|--------------|---------------|---------------|
| SentinelOne | `SentinelAgent.exe`, `SentinelServiceHost.exe`, `SentinelStaticEngine.exe`, `LogProcessorService.exe` | `SentinelAgent`, `SentinelStaticEngine` | `HKLM\SOFTWARE\Sentinel Labs` |
| CrowdStrike Falcon | `CSFalconService.exe`, `CSFalconContainer.exe`, `csagent.exe` | `CSFalconService` | `HKLM\SYSTEM\CrowdStrike`, `HKLM\SOFTWARE\CrowdStrike` |
| Microsoft Defender | `MsSense.exe`, `SenseIR.exe`, `MpCmdRun.exe`, `MsMpEng.exe` | `Sense`, `WinDefend`, `WdNisSvc` | `HKLM\SOFTWARE\Microsoft\Windows Defender` |
| Elastic Agent | `elastic-agent.exe`, `elastic-endpoint.exe`, `filebeat.exe` | `Elastic Agent`, `Elastic Endpoint` | `HKLM\SOFTWARE\Elastic` |
| Carbon Black | `cb.exe`, `CbDefense.exe`, `RepMgr.exe`, `CbOsR.exe` | `CbDefense`, `CarbonBlack` | `HKLM\SOFTWARE\CarbonBlack` |
| Sophos Intercept X | `SophosHealth.exe`, `SSPService.exe`, `SophosFileScanner.exe`, `SophosNtpService.exe` | `Sophos Endpoint Defense`, `SophosNtpService` | `HKLM\SOFTWARE\Sophos` |
| Cortex XDR | `cyserver.exe`, `CortexXDR.exe`, `traps.exe`, `cytool.exe` | `CortexXDR`, `cyserver` | `HKLM\SOFTWARE\Palo Alto Networks` |

### Linux Indicators

| Product | Process Names | Service/Unit Names | File Paths |
|---------|--------------|-------------------|------------|
| SentinelOne | `sentinelone-agent`, `sentinelctl` | `sentinelone.service` | `/opt/sentinelone/` |
| CrowdStrike Falcon | `falcon-sensor`, `falconctl` | `falcon-sensor.service` | `/opt/CrowdStrike/` |
| Microsoft Defender | `mdatp`, `wdavdaemon` | `mdatp.service` | `/opt/microsoft/mdatp/` |
| Elastic Agent | `elastic-agent`, `elastic-endpoint` | `elastic-agent.service` | `/opt/Elastic/Agent/` |
| Carbon Black | `cbagentd`, `cbdaemon` | `cbagentd.service` | `/opt/carbonblack/` |
| Sophos | `sophos-spl`, `av` | `sophos-spl.service` | `/opt/sophos-spl/` |
| Cortex XDR | `traps_daemon`, `cortex-xdr` | `traps_daemon.service` | `/opt/traps/` |

### Network Indicators

| Product | Beacon Destinations | Update Domains | Ports |
|---------|-------------------|----------------|-------|
| SentinelOne | `*.sentinelone.net` | `management-*.sentinelone.net` | 443 |
| CrowdStrike | `ts01-b.cloudsink.net`, `*.crowdstrike.com` | `falcon.crowdstrike.com` | 443 |
| Microsoft Defender | `*.securitycenter.windows.com` | `*.wdcp.microsoft.com` | 443 |
| Elastic | Varies (self-hosted or cloud: `*.elastic-cloud.com`) | `artifacts.elastic.co` | 443, 9200, 8220 |
| Carbon Black | `*.conferdeploy.net`, `defense-*.conferdeploy.net` | `updates2.cdc.carbonblack.io` | 443 |
| Sophos | `*.sophos.com`, `*.sophosxl.net` | `sophosupd.sophos.com` | 443 |
| Cortex XDR | `*.traps.paloaltonetworks.com` | `distributions.traps.paloaltonetworks.com` | 443 |

## Engagement Tempo Presets

Based on detected product capabilities, adjust engagement parameters:

### Tempo: STEALTH (SentinelOne, Cortex XDR with PAN firewall)

Autonomous response products with sub-second detection.

- Beacon interval: 300-600s with 50% jitter
- Enumeration spacing: 60s between commands
- No process injection
- No credential dumping tools — config file harvest only
- Persistence: 3 mechanisms minimum (dual-beacon + scheduled task/cron)
- Harvest-to-persist: establish ALL persistence before ANY enumeration
- File operations: memory-resident only, no disk writes

### Tempo: CAREFUL (CrowdStrike, Defender+Copilot, Sophos)

Products with strong detection but analyst-gated response.

- Beacon interval: 120-300s with 30% jitter
- Enumeration spacing: 30s between commands
- LOLBins preferred over custom tools
- Credential access via config files, avoid LSASS
- Persistence: dual-beacon standard (persist-swarm default)
- PowerShell avoided if Defender detected

### Tempo: STANDARD (Elastic, Carbon Black standalone)

Detection-focused products without auto-containment.

- Beacon interval: 60-120s with 20% jitter (default)
- Standard enumeration pace
- Standard tooling (still prefer LOLBins per existing OPSEC rules)
- Standard persistence (persist-swarm default)

### Tempo: AGGRESSIVE (No EDR detected, or unconfigured product)

No detection capability identified, or product installed but not running.

- Beacon interval: 30-60s with 10% jitter
- Rapid enumeration acceptable
- Full tooling available
- Still maintain dual-beacon persistence (operational discipline)

### Tempo: SOAR-AWARE (Tines, Splunk SOAR detected via network/config)

SOAR platform detected — any upstream detection triggers automated response.

- Inherits tempo from detected EDR product (Tines/SOAR is the accelerator, not detector)
- If EDR tempo is STANDARD or higher: upgrade to CAREFUL
- Compress time between initial access and persistence establishment
- Assume any alert = immediate automated containment

## SOAR Detection Methods

SOAR products (Tines, Splunk SOAR) have no endpoint agent. Detect via:

- Network traffic to SOAR management domains
- Configuration files referencing SOAR webhooks
- Integration tokens/keys in environment variables or config files
- DNS resolution patterns to `*.tines.com`, `*.splunk.com/soar`
- Documentation or deployment artifacts on compromised hosts

## Product Health Assessment

A detected product may not be actively protecting. Check:

| Indicator | Healthy | Degraded/Unconfigured |
|-----------|---------|----------------------|
| Agent process | Running, consuming CPU | Missing, stopped, or zombie |
| Service status | Running, auto-start | Stopped, manual, disabled |
| Last update | Within 7 days | Months old or never |
| Policy state | Managed, reporting to console | Standalone, local-only policy |
| Network connectivity | Reaching management server | DNS failures, blocked outbound |

**Degraded product = lower tempo bracket.** A stopped SentinelOne agent gets
STANDARD tempo, not STEALTH. But report the degraded state — it may be
re-enabled remotely.

---

## Changelog

| Date | Change | Author |
|------|--------|--------|
| 2026-12-22 | Initial matrix: 8 products, fingerprints, tempo presets | #588 |
