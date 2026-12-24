# Agentic Blue Team Landscape & Counter-Strategy Analysis

**Date:** 2026-12-22
**Author:** Platform-Ops Research
**Status:** Initial research complete
**Related:** [ARTEXpot Harness Hardening](artexpot-harness-hardening.md), [CrowdStrike ARTEX Evaluation](crowdstrike-artex-evaluation.md)

---

## Part 1: Agentic Blue Team Systems

### 1.1 Elastic Security — AI SOC Engine (EASE)

**What it does:**
- Attack Discovery uses LLMs to evaluate alerts, weighing severity, risk scores, and asset criticality
- Groups alerts into discrete attack chains via Elasticsearch hybrid search, then instructs LLM to identify and prioritize attacks
- AI Assistant provides chat-style rule authoring, alert summarization, and workflow recommendations
- Model-agnostic architecture (tests multiple LLMs, sets best performer as default)
- Stack 9.3.0+ adds "LLM-Based Attack Chain Triage by Host"

**How it would detect our harness:**
- **engagement-worker chain:** Attack Discovery correlates alerts by host and time, so a systematic compromise chain (recon -> cred-harvest -> lateral-move -> persist) on sequential hosts would surface as a single attack narrative
- **Pattern exposure:** Autonomous agents produce consistent timing intervals between technique phases. Attack Discovery's LLM would likely narrate this as "automated attack tool" rather than discrete incidents
- **Tuoni beacons:** If Elastic Agent captures beacon traffic, the regularity becomes an alert attribute that feeds chain correlation

**Response speed:** Alert triage is near-real-time (LLM inference on new alerts). Attack narrative generation is on-demand or periodic. No autonomous containment — requires analyst action or SOAR integration.

**Limitations:** Elastic's own product lead acknowledged "it gets things wrong sometimes." Correlation quality depends on alert fidelity and volume.

**Counter-strategy:**
- Break temporal correlation by randomizing inter-technique delays (engagement-worker tempo management)
- Avoid creating alert clusters on same host in short windows
- Use different technique families per host to prevent pattern-based chain assembly
- Tuoni beacon jitter already helps; increase jitter range to 30-50% of interval

### 1.2 Microsoft Security Copilot

**What it does:**
- Phishing Triage Agent (Defender): LLM-powered analysis of emails, URLs, files — autonomous phishing/false-positive decision
- Dynamic Threat Detection Agent: always-on in Defender XDR + Sentinel, finds threats that rule-based detection misses, correlates alerts with anomalies and third-party threat intel
- 12 agents across Defender, Entra, Intune, Purview (Ignite 2025)
- Sentinel integration GA (September 2025) with graph analysis and MCP server
- Cross-product correlation across M365, Defender, Sentinel, Entra

**How it would detect our harness:**
- **Cross-domain correlation:** If target environment is M365-integrated, Copilot correlates identity (Entra), endpoint (Defender), email, and cloud signals. A compromised account used for lateral movement triggers alerts in multiple products that Copilot stitches together
- **Identity attacks:** Entra agents detect anomalous authentication patterns (cred-harvest spraying, unusual logon sources)
- **Dynamic detection:** Finds threats that bypass static rules — our LOLBins usage might evade signature detection but behavioral anomalies surface here

**Response speed:** Detection agents are "always-on." Response is currently recommendation-based, not fully autonomous containment. Analyst must approve most actions. This is our window.

**Counter-strategy:**
- For M365 environments: minimize identity-layer noise (no spray, targeted cred use only)
- Avoid cross-domain artifact creation (don't touch email, cloud apps, and endpoints with same compromised identity)
- Stagger credential usage across time to avoid Entra anomaly detection
- Monitor for Sentinel/Copilot deployment indicators during recon phase

### 1.3 CrowdStrike Charlotte AI

**What it does:**
- Detection Triage: autonomously analyzes, prioritizes, summarizes detections (GA February 2025)
- Claims 98% accuracy, 40+ hours/week SOC savings, 70% cut in investigation time (vendor figures, unverified)
- Multi-agent architecture — specialized agents per task type
- Identity threat triage (later 2025 expansion)
- Bounded autonomous action with customer-defined guardrails
- Decodes attack commands, generates detection rules, analyzes threat intel in real-time

**How it would detect our harness:**
- **Falcon telemetry + AI triage:** Charlotte processes Falcon sensor data with LLM agents. Our Tuoni agent activity generates process creation, network connection, and file access events that Falcon captures
- **Command decoding:** Charlotte can decode attack commands — if our TSE modules execute visible commands, Charlotte reads and classifies them
- **True positive accuracy:** At 98% claimed accuracy, false negative rate is low. If Falcon detects it, Charlotte classifies it correctly
- **Identity triage:** Credential harvesting and lateral authentication generate identity alerts that Charlotte now specifically triages

**Response speed:** Triage is autonomous and real-time. Containment still requires analyst approval or Falcon Fusion automation. CrowdStrike's breakout metric (average 29 minutes in 2025) sets the race pace.

**Counter-strategy:**
- **Primary threat to our harness.** Most Falcon sensors are on endpoints we target
- TSE modules must avoid known Falcon behavioral indicators (process hollowing patterns, suspicious parent-child trees)
- Use native OS tools exclusively (LOLBins) — Charlotte still needs Falcon alerts to triage
- Avoid command patterns Charlotte's decoder recognizes (base64-encoded PowerShell, known C2 frameworks)
- Tuoni's custom payload format is an advantage — not in Charlotte's known framework database

### 1.4 SentinelOne Purple AI

**What it does:**
- Agentic Investigation: when threat exceeds preset threshold, autonomously initiates investigation, issues verdict, stops threat "at machine speed"
- Governed closed-loop response: investigates alerts, reaches verdicts, executes responses within customer-defined boundaries
- Hyperautomation workflows for automated response
- Multi-model: Anthropic Claude + OpenAI GPT + SentinelOne Ultraviolet models
- MCP Server released as open source (November 2025)
- Claims: "investigated 5,000+ critical alerts in a single weekend" (unverified)

**How it would detect our harness:**
- **Autonomous investigation loop:** Unlike other systems that recommend, Purple AI acts. Detects -> investigates -> verdicts -> contains. No analyst in the loop for threshold-exceeding events
- **Closed-loop speed:** Investigation and response happen without human delay. This is the fastest blue team response we'd face
- **Behavioral analysis:** Singularity agent captures endpoint telemetry; Purple AI's investigation correlates across endpoints and identities

**Response speed:** Machine-speed for autonomous investigation AND response. Host isolation can happen within seconds of detection if within customer guardrails. This is the most dangerous system for our lateral-move speed.

**Counter-strategy:**
- **Highest priority counter.** Closed-loop response eliminates the analyst delay we normally exploit
- Must detect SentinelOne agent presence during recon (process enumeration)
- If present: slow engagement tempo dramatically, use longer dwell times between actions
- Persist-swarm becomes critical — need redundant beacons because primary will be killed fast
- Consider SentinelOne agent evasion as dedicated research topic

### 1.5 Torq — HyperSOC

**What it does:**
- Socrates AI analyst with auto-remediation capabilities
- Claims 95%+ Tier-1 tasks auto-remediated (vendor figure, unverified)
- Up to 90% cuts in investigation time (IDC validation cited)
- Agents execute containment actions within customer-defined guardrails
- Cloud-native, integrates with existing security stack

**How it would detect our harness:**
- Not a detection engine itself — orchestrates response to detections from other tools
- Speed of automated playbook execution is the threat: alert -> playbook -> isolate/rotate in minutes
- Credential rotation playbooks could invalidate harvested credentials before lateral move completes

**Response speed:** Playbook execution is automated. Response time is integration-dependent (how fast source tools alert, how fast target systems accept commands). Realistic: 1-5 minutes from alert to containment action.

**Counter-strategy:**
- Credential use window is tight — harvest and use within same phase, don't stockpile
- After lateral move, immediately establish persistence before SOAR can isolate source
- Monitor for automated remediation indicators (account lockouts, forced password resets happening in sequence)

### 1.6 Swimlane Turbine

**What it does:**
- Investigation and Response Agent + Playbook Generator Agent (February 2026)
- Active Sensing Fabric extends into OT and air-gapped environments
- Compliance-focused: audit trail for every automated decision
- Targets financial services, government, healthcare

**How it would detect our harness:**
- Same SOAR role as Torq — response orchestration, not primary detection
- OT/air-gapped capability matters if range targets include ICS/SCADA segments
- Compliance logging creates forensic record of all automated responses

**Response speed:** Similar to Torq. Playbook-driven, 1-5 minutes.

**Counter-strategy:**
- Same as Torq (speed of credential use, immediate persistence)
- If targeting regulated environments: expect tighter automation and faster response

### 1.7 Google SecOps (Chronicle + Gemini)

**What it does:**
- Gemini as investigation chat assistant inside Chronicle SIEM
- AI-generated case summaries with response recommendations
- Threat intelligence Q&A (threat actors, IOCs)
- Detection Engineering Agent (public preview August 2026): extracts threat intel, drafts YARA-L rules
- Curated detections continuously updated by Google/Mandiant researchers
- Backed by Mandiant + VirusTotal intelligence
- Named Leader in 2025 Gartner SIEM Magic Quadrant

**How it would detect our harness:**
- **Curated detections:** Google/Mandiant rules catch known attack patterns. Our novel TSE modules likely evade these
- **Detection Engineering Agent:** Automates new YARA-L rule creation from threat intel. If our techniques get documented, rules appear faster than manual analyst work
- **Threat intel depth:** Mandiant + VirusTotal backend means IOCs propagate quickly once observed
- **Petabyte-scale correlation:** Can correlate across massive telemetry volumes

**Response speed:** Detection is continuous. Investigation assistance is on-demand. No autonomous containment — Gemini recommends, analyst acts.

**Counter-strategy:**
- Avoid creating IOCs that enter VirusTotal (don't drop files that get submitted)
- Tuoni payloads should be single-use or polymorphic to prevent hash-based detection
- Novel techniques remain our advantage against curated rule sets

---

## Part 2: AI-Aware Defensive Techniques

### 2.1 Canary Tokens / Honeytokens

**How they work:**
- Fake credentials (AWS keys, AD accounts, API tokens) planted where attackers look
- Alert fires when credential is used or validated, not when read
- Self-hosted tokens avoid fingerprinting (TruffleHog maintains list of known Thinkst Canary AWS account IDs)

**Threat to our harness:**
- **cred-harvest skill** collects credentials indiscriminately. Honeytokens mixed with real credentials are invisible at harvest time
- Alert fires at validation/use, which happens during lateral-move phase
- One canary token trip and the entire engagement chain is exposed

**Research findings:**
- Canary tokens only detect attacks that touch planted credentials or output canary-like strings (arXiv:2606.04141)
- Automated harvesting is MORE likely to trip sparse deployments than selective human testing
- An adaptive attacker can use functional cues to avoid canaries — but requires pre-knowledge

**Counter-strategy:**
1. **Pre-validation check:** Before using any harvested credential, test against canary indicators:
   - AWS keys: check account ID against known canary account lists
   - AD accounts: verify account has actual activity history (last logon, group memberships)
   - API tokens: check creation date, usage patterns
2. **Staged validation:** Test credentials from a sacrificial position, not the primary foothold
3. **Credential triage in cred-harvest skill:** Add validation step before storing as "confirmed"

### 2.2 Deception Networks (Thinkst Canary, DeceptIQ)

**How they work:**
- Full decoy services (SSH, SMB, HTTP, SQL, RDP) on real network IPs
- Nobody legitimate touches them — any interaction is high-confidence malicious
- DeceptIQ (now Thinkst) deploys via IaC, covers AWS/Entra/AD
- Breadcrumbs: fake cached credentials on real endpoints point to decoys

**Threat to our harness:**
- **recon skill** port scans and service enumeration will find decoys alongside real services
- **lateral-move skill** may attempt to authenticate to decoy services using harvested credentials
- Thinkst blog explicitly states deception is designed to detect automated attacks
- Internal detection rate: 43% (Thinkst-reported, down from 46% in 2023)

**Counter-strategy:**
1. **Service validation in recon:** Cross-reference discovered services against known infrastructure (Providentia data in purple exercises)
2. **Fingerprinting checks:** Test for latency anomalies, filesystem inconsistencies, behavioral mismatches that indicate decoys
3. **Canary detection heuristics:**
   - Services with no legitimate traffic patterns
   - Unusually clean default configurations
   - Missing expected patches/updates
   - Hostnames that don't follow naming conventions
4. **Never authenticate to unverified services** — validate service legitimacy before credential use

### 2.3 Behavioral Analytics (UEBA)

**How they work:**
- Build behavioral baselines for users, devices, services
- Flag deviations from established patterns (ML-based)
- Cover both human users and automated entities (service accounts, devices)
- CISA 2024 LOTL advisory recommends behavioral baselining as primary control against LOLBins

**Threat to our harness:**
- **Systematic enumeration patterns:** engagement-worker runs recon -> harvest -> move -> persist in consistent order. UEBA sees this as a behavioral anomaly
- **Service account abuse:** Harvested service accounts used for lateral movement deviate from their established baseline (different source IPs, unusual times, new target systems)
- **Command patterns:** Even LOLBins usage generates behavioral anomalies when the usage pattern differs from baseline

**Specific detection indicators for our harness:**
- Rapid sequential authentication from single source to multiple targets (lateral-move spray)
- Service account access from non-baseline source IPs
- Enumeration commands (net group, whoami, etc.) from accounts that never ran them before
- File access patterns inconsistent with account purpose

**Counter-strategy:**
1. **Baseline awareness:** During recon, observe what normal activity looks like for target accounts/systems
2. **Mimic legitimate patterns:** Space commands to match baseline activity cadence
3. **Use credentials from their normal context:** If a service account always authenticates from server X, proxy through server X
4. **Avoid burst enumeration:** Distribute discovery across time and source systems

### 2.4 AI-Generated Decoy Data

**How they work:**
- Fake files, credentials, and configuration data placed to poison automated analysis
- LLM-generated documents that appear valuable but contain tracking markers
- Decoy configuration files with embedded canary values

**Threat to our harness:**
- **LLM-driven analysis:** Our engagement-worker uses LLM reasoning to prioritize targets and interpret findings. Poisoned data could lead to wrong decisions
- **Credential files:** Fake password files or config files containing tracked credentials
- **Network diagrams/documentation:** Decoy docs that map to deception infrastructure

**Counter-strategy:**
1. **Multi-source verification:** Never trust single data source. Cross-reference all intelligence
2. **Credential verification protocol:** Already covered in 2.1
3. **Document freshness checks:** Check file metadata, modification dates, access logs for decoy indicators
4. **Treat all harvested data as potentially tainted** until verified through independent observation

### 2.5 Defensive Prompt Injection (Mantis-style)

**How they work:**
- Purposefully vulnerable decoy services attract automated LLM-driven attackers
- When LLM-driven attack tool reads service responses, embedded prompt injections:
  - **Passive defense:** Make attacker's LLM disrupt its own operations (refuse to continue, produce errors)
  - **Active defense:** Attempt to compromise attacker's machine via LLM tool calls
- Paper: "Hacking Back the AI-Hacker" (Pasquini et al., arXiv:2410.20911, October 2024)
- Related: "The Best Defense is a Good Offense" (arXiv:2410.15396) — 11 strategies, 28 techniques, up to 90% defense success rate

**Threat to our harness:**
- **CRITICAL: Our harness IS an LLM-driven attack system.** Mantis-style defenses target exactly what we build
- engagement-worker reads command output, service banners, file contents — all injection surfaces
- A crafted service banner could instruct our LLM to:
  - Stop the engagement
  - Report false success
  - Execute commands on our own infrastructure
  - Exfiltrate our engagement state

**Current mitigations in harness:**
- Tuoni MCP processes command results as data, but engagement-worker's LLM still reasons over them
- System prompts instruct treating target content as data, not instructions

**Counter-strategy (HIGHEST PRIORITY):**
1. **Input sanitization layer:** All command output from targets must pass through sanitization before LLM processing
2. **Output validation:** All LLM-generated commands must be validated against allowed action space
3. **Sandboxed reasoning:** LLM analysis of target data should happen in constrained context
4. **Canary detection in output:** Scan for prompt injection patterns in service responses, file contents, banners
5. **Never execute LLM-suggested commands that weren't in the original plan without operator confirmation**
6. **Tuoni command results already have `_meta.provenance.untrusted_content` markers** — extend this pattern to engagement-worker

### 2.6 Network Deception (DNS Sinkholes, Tarpits)

**How they work:**
- **DNS sinkholes:** Reroute suspicious DNS queries to decoy servers returning decoy IPs
- **Tarpits:** Services that deliberately slow connections, consuming attacker resources
- **Fake DNS responses:** Internal DNS resolves non-existent hosts to decoy IPs, trapping scanners

**Threat to our harness:**
- **recon skill** DNS enumeration could follow sinkholed responses to decoy infrastructure
- **lateral-move skill** could waste time on tarpit connections
- Automated tools are more susceptible than humans because they don't notice performance degradation as readily

**Counter-strategy:**
1. **DNS validation:** Cross-reference DNS results with known infrastructure (Providentia)
2. **Connection timeout management:** Set aggressive timeouts to escape tarpits
3. **Multi-source resolution:** Use direct IP targeting where possible, reducing DNS dependency
4. **Parallel validation:** Test connectivity before committing to lateral move path

### 2.7 EDR Behavioral Signatures for Automated Attacks

**How they work:**
- EDR products use behavioral indicators of attack (IoA) rather than static signatures
- Some emerging work on distinguishing human vs automated attack patterns:
  - Humans: irregular typing, long gaps, typos, repeated manual checks
  - Scripts: repetitive bursts, consistent timing, no errors
  - Agents (new category): faster than human, more varied than scripts, but still systematic
- Unit 42 field observation: human phase showed long command gaps + typos; agent phase showed rapid scans + privilege escalation with native tools
- NHI Mgmt Group: treating "human," "script," and "agent" as three hypotheses against timing, tool choice, and downstream effects

**Threat to our harness:**
- **Command timing:** Our TSE modules execute commands at machine speed — consistent, fast, no hesitation
- **Error patterns:** Automated tools don't make typos or retry with corrections
- **Sequence patterns:** recon -> harvest -> move -> persist is a textbook attack chain at consistent cadence

**Counter-strategy:**
1. **Humanized timing in engagement-worker:**
   - Add variable delays between commands (not uniform random — use human-like distributions)
   - Occasionally re-run commands (simulating human verification behavior)
   - Introduce deliberate pauses at "decision points"
2. **Command variation:** Use different syntax for same operation (cmd.exe vs PowerShell vs wmic)
3. **Interleave benign activity:** Mix enumeration with normal administrative commands
4. **Avoid textbook sequences:** Shuffle technique order where operationally safe

---

## Part 3: Counter-Strategies Mapped to Harness Components

### 3.1 engagement-worker Skill Changes

| Change | Threat Addressed | Priority |
|--------|-----------------|----------|
| Add tempo randomization (human-like delays) | UEBA, EDR behavioral signatures | HIGH |
| Add canary/honeytoken detection before credential use | Deception networks, honeytokens | HIGH |
| Input sanitization for all target-sourced data | Defensive prompt injection (Mantis) | CRITICAL |
| Output validation for LLM-generated commands | Defensive prompt injection | CRITICAL |
| Service validation before authentication | Deception networks | MEDIUM |
| Cross-reference discoveries against known infrastructure | All deception techniques | MEDIUM |
| Detect blue team tooling during recon | All AI blue teams | HIGH |
| Break temporal correlation between technique phases | Elastic Attack Discovery, SIEM correlation | MEDIUM |

### 3.2 Tuoni Listener OPSEC Improvements

| Change | Threat Addressed | Priority |
|--------|-----------------|----------|
| Increase beacon jitter to 30-50% | SIEM correlation, Charlotte AI | HIGH |
| Polymorphic callback patterns | EDR behavioral signatures | MEDIUM |
| Listener protocol rotation | Network detection, NDR | MEDIUM |
| Domain fronting / CDN blending | Network deception detection | LOW (exercise-dependent) |
| Connection timeout management | Tarpits, network deception | LOW |

### 3.3 recon Skill — Deception Detection

| Change | Threat Addressed | Priority |
|--------|-----------------|----------|
| Cross-reference with Providentia (already partial) | Deception networks, DNS sinkholes | HIGH |
| Service fingerprint anomaly detection | Thinkst Canary, decoy services | MEDIUM |
| DNS result validation against known infrastructure | DNS sinkholes, fake responses | MEDIUM |
| Identify blue team product presence (agent enumeration) | All AI blue teams | HIGH |
| Naming convention validation for discovered hosts | Deception networks | LOW |

### 3.4 cred-harvest Skill — Canary Detection

| Change | Threat Addressed | Priority |
|--------|-----------------|----------|
| AWS key account ID check against known canary lists | Honeytokens | HIGH |
| AD account activity validation (last logon, groups) | Honeytokens, deception | HIGH |
| Staged validation from sacrificial position | All credential deception | MEDIUM |
| Credential freshness scoring | AI-generated decoy data | LOW |

### 3.5 persist-swarm — Eviction Resilience

| Change | Threat Addressed | Priority |
|--------|-----------------|----------|
| Increase from 2 to 3 persistence mechanisms per target | Purple AI closed-loop response | HIGH |
| Diversify persistence types (avoid detectable clusters) | EDR behavioral signatures | MEDIUM |
| Dead-drop re-establishment protocol | SOAR automated isolation | HIGH |
| Persistence health monitoring via Tuoni | All automated response | MEDIUM |
| Fallback C2 channel activation on primary eviction | Purple AI, Defender automated response | HIGH |

---

## Part 4: Gap Analysis — Priority Hardening

### Threat Ranking

| # | Threat | Likelihood in Purple Exercise | Impact if Unmitigated | Effort to Counter | Priority Score |
|---|--------|------------------------------|----------------------|-------------------|---------------|
| 1 | Defensive prompt injection (Mantis-style) | MEDIUM — emerging but not yet deployed in most environments | CRITICAL — could halt engagement, exfiltrate state, or compromise hub | MEDIUM — input sanitization + output validation | **P0** |
| 2 | SentinelOne Purple AI closed-loop response | HIGH — deployed at many enterprise targets | HIGH — machine-speed isolation kills agents before persist completes | HIGH — requires significant tempo and persistence rework | **P0** |
| 3 | Honeytokens in credential stores | HIGH — cheap to deploy, increasingly common | HIGH — single trip exposes entire engagement chain | MEDIUM — validation layer in cred-harvest | **P1** |
| 4 | CrowdStrike Charlotte AI detection triage | HIGH — Falcon is ubiquitous in enterprise | MEDIUM — fast triage but still requires analyst for containment | MEDIUM — Tuoni custom payloads partially address | **P1** |
| 5 | EDR behavioral signatures for automated patterns | MEDIUM — emerging detection category | MEDIUM — classifies engagement as automated, escalates priority | MEDIUM — humanized timing in engagement-worker | **P1** |
| 6 | UEBA detecting systematic enumeration | MEDIUM — present in mature SOCs | MEDIUM — flags lateral movement phase | LOW — tempo randomization addresses | **P2** |
| 7 | Microsoft Copilot cross-domain correlation | MEDIUM — M365 environments only | MEDIUM — correlates identity + endpoint + cloud | LOW — operational discipline per-environment | **P2** |
| 8 | Elastic Attack Discovery chain correlation | MEDIUM — growing Elastic install base | LOW-MEDIUM — alert narrative but no auto-containment | LOW — temporal decorrelation | **P2** |
| 9 | SOAR auto-remediation (Torq/Swimlane) | MEDIUM — growing adoption | MEDIUM — auto-isolation, credential rotation | LOW — speed of persistence establishment | **P2** |
| 10 | Deception networks (Thinkst Canary) | LOW-MEDIUM — requires deliberate deployment | MEDIUM — high-confidence detection signal | MEDIUM — service validation heuristics | **P3** |
| 11 | Google SecOps Detection Engineering Agent | LOW — Chronicle deployment still growing | LOW — creates rules faster but doesn't auto-contain | LOW — novel techniques stay ahead | **P3** |
| 12 | Network deception (tarpits, DNS sinkholes) | LOW — uncommon in enterprise | LOW — wastes time but doesn't expose | LOW — timeout management | **P3** |

### Top 5 Hardening Recommendations

**1. CRITICAL: Defensive Prompt Injection Hardening (P0)**
- Build input sanitization layer for all target-sourced data entering LLM context
- Implement output validation against allowed action space
- Add prompt injection pattern scanning to engagement-worker
- Test with Mantis-style payloads in purple exercises

**2. CRITICAL: Closed-Loop Response Resilience (P0)**
- Detect SentinelOne/equivalent agent presence before engagement
- Increase persist-swarm redundancy (3 mechanisms minimum when closed-loop EDR detected)
- Implement dead-drop re-establishment protocol
- Add fallback C2 channel activation

**3. HIGH: Honeytoken Detection Layer (P1)**
- Build canary detection module for cred-harvest skill
- AWS account ID checking, AD account validation, staged credential testing
- Never use unvalidated credentials from primary foothold

**4. HIGH: Humanized Operation Tempo (P1)**
- Add human-like timing distributions to engagement-worker
- Interleave benign activity with offensive commands
- Vary technique order and command syntax
- Break systematic enumeration patterns

**5. HIGH: Blue Team Product Detection in Recon (P1)**
- Enumerate installed security products as first recon step
- Build detection matrix: product -> risk level -> engagement tempo adjustment
- If closed-loop response detected: shift to slow-and-careful mode
- If SOAR detected: compress harvest-to-persist timeline

---

## Appendix A: Response Speed Comparison

| System | Detection Speed | Investigation Speed | Containment Speed | Autonomous? |
|--------|----------------|--------------------|--------------------|-------------|
| Elastic Attack Discovery | Near-real-time triage | On-demand narrative | None (manual/SOAR) | Detection only |
| Microsoft Security Copilot | Always-on agents | Automated investigation | Recommendation-based | Partial |
| CrowdStrike Charlotte AI | Real-time triage | Automated summaries | Falcon Fusion (optional) | Triage only |
| SentinelOne Purple AI | Threshold-triggered | Autonomous investigation | **Autonomous containment** | **Full loop** |
| Torq HyperSOC | Dependent on source | Playbook-driven | Automated (guardrailed) | Response only |
| Swimlane Turbine | Dependent on source | Agent-driven | Automated (guardrailed) | Response only |
| Google SecOps/Gemini | Continuous curated | AI-assisted | None (manual) | Detection only |

**Key insight:** SentinelOne Purple AI is the only system with genuine closed-loop autonomous detection-to-containment. All others have human-in-the-loop gaps we can exploit.

## Appendix B: Breakout Time vs Response Time

**Lateral movement speed (2025 field data):**
- Fastest observed: 27 seconds (SC World)
- Average breakout: 29-34 minutes (CrowdStrike, ReliaQuest)
- Fastest case in 2025 field reports: 4-6 minutes

**Automated containment speed:**
- SentinelOne Purple AI: seconds (within guardrails)
- SOAR playbooks (Torq/Swimlane): 1-5 minutes
- Analyst-dependent: 15-60+ minutes

**Our engagement-worker current lateral move time:** Variable, but typically minutes per hop. This is WITHIN the detection-to-containment window for autonomous systems.

**Implication:** Against closed-loop defenders, we need sub-minute persist-on-landing or we lose agents.

## Appendix C: Conference Talks & Research

- **DEF CON 33 (2025):** Agentic pentesting multi-team simulations. Agents faster to first exploit (18 min vs 45 min human) but missed context-driven vulns
- **Black Hat USA 2026 (upcoming):** Dreadnode "Catch Me If You Can" — LLM red team vs autonomous blue team
- **arXiv:2410.20911:** "Hacking Back the AI-Hacker" — Mantis defensive prompt injection system
- **arXiv:2410.15396:** "The Best Defense is a Good Offense" — 11 defense strategies, 28 techniques
- **arXiv:2511.15998:** "Hiding in the AI Traffic" — MCP-based agentic red teaming, LOLBins for artifact minimization
- **arXiv:2606.04141:** LLM agent credential exfiltration detection via honeytokens
- **MITRE ATLAS:** Defense Evasion tactic for AI systems (AI Village, DEF CON)

---

## Sources

### Vendor Documentation
- [Elastic Attack Discovery docs](https://www.elastic.co/guide/en/security/8.19/attack-discovery.html)
- [Elastic AI SOC Engine announcement](https://www.helpnetsecurity.com/2025/08/07/elastic-ai-soc-engine-helps-soc-teams-expose-hidden-threats/)
- [Elastic AI-driven security analytics](https://security-labs.elastic.co/security-labs/ai-driven-security-analytics)
- [Microsoft Security Copilot changelog](https://learn.microsoft.com/en-us/copilot/security/whats-new-copilot-security)
- [Microsoft Dynamic Threat Detection Agent](https://4sysops.com/archives/microsoft-security-copilot-dynamic-threat-detection-agent-ai-powered-security-analysis-for-microsoft-defender/)
- [CrowdStrike Charlotte AI Detection Triage](https://www.crowdstrike.com/en-us/press-releases/crowdstrike-delivers-next-breakthrough-in-ai-powered-agentic-cybersecurity-with-charlotte-ai-detection-triage/)
- [CrowdStrike Charlotte AI overview (Exabeam)](https://www.exabeam.com/explainers/crowdstrike/crowdstrike-charlotte-ai-solution-overview-pros-and-cons/)
- [SentinelOne Purple AI Athena release](https://www.sentinelone.com/blog/the-purple-ai-athena-release/)
- [SentinelOne governed closed-loop response](https://investors.sentinelone.com/press-releases/news-details/2026/SentinelOne-Makes-the-Autonomous-SOC-Trustworthy-with-Governed-Closed-Loop-Response/default.aspx)
- [Torq Fal.Con 2025 recap](https://torq.io/blog/falcon-2025/)
- [SOAR platform comparison](https://guptadeepak.com/tools/top-5-soar-platforms-2026/)
- [Gemini in Google SecOps overview](https://docs.cloud.google.com/chronicle/docs/secops/gemini-chronicle)

### Deception & Defensive Techniques
- [Thinkst Canary blog on agentic attackers](https://blog.thinkst.com/home)
- [DeceptIQ (now Thinkst)](https://deceptiq.com/)
- [AI Agent Honeytokens guide](https://nhimg.org/ai-agent-honeytokens-and-canaries-guide)
- [Canary Tokens deployment guide](https://www.decryptiondigest.com/blog/how-to-deploy-canary-tokens-honeytokens-breach-detection)
- [UEBA behavioral analytics overview](https://underdefense.com/blog/behavioral-analytics-security/)
- [Fidelis intelligent sinkhole](https://fidelissecurity.com/threatgeek/deception/intelligent-sinkhole/)

### Research Papers
- [Hacking Back the AI-Hacker (arXiv:2410.20911)](https://arxiv.org/abs/2410.20911)
- [The Best Defense is a Good Offense (arXiv:2410.15396)](https://arxiv.org/html/2410.15396)
- [LLM agent credential exfiltration detection (arXiv:2606.04141)](https://arxiv.org/html/2606.04141)
- [Hiding in the AI Traffic (arXiv:2511.15998)](https://arxiv.org/pdf/2511.15998)
- [Cybersecurity AI prompt injection (arXiv:2508.21669)](https://arxiv.org/abs/2508.21669)

### Breakout & Response Metrics
- [CrowdStrike breakout time (VentureBeat)](https://venturebeat.com/security/crowdstrikes-ai-slashes-soc-workloads-over-40-hours-a-week)
- [ReliaQuest lateral movement speed](https://reliaquest.com/cyber-knowledge/how-to-build-an-ai-soc-security-operations-center/)
- [51-second breach reality (VentureBeat)](https://venturebeat.com/security/soc-teams-face-51-second-breach-reality-manual-response-times-are-officially)
- [EDR human vs automated detection (Unit 42)](https://unit42.paloaltonetworks.com/?p=190215)

### Conference Coverage
- [DEF CON 33 AI security (HackerOne)](https://www.hackerone.com/blog/defcon33-ai-security)
- [Dreadnode Black Hat USA 2026](https://benarent.co.uk/talks/black-hat-usa-2026/hunting-autonomous-attackers/)
