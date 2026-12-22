# CrowdStrike ARTEX Evaluation

**Date:** 2026-12-22
**Author:** Platform-ops research
**Status:** Complete
**Epic:** #497 (ARTEX-inspired multi-threaded engagement architecture)

## Executive Summary

CrowdStrike ARTEX is **not a CrowdStrike product**. ARTEX is an open-source
multi-agent AI penetration testing framework that CrowdStrike (along with
Microsoft, Google TIG, and the FBI) is **reporting on** as a threat. It was
built by a developer using the pseudonym "Autumn-27", published July 2026
under AGPL-3.0, and taken offline October 8, 2026 after government attention.
Forks and a commercial "ARTEX PRO" variant persist.

Our internal epic #497 already adapts ARTEX's key architectural patterns
(dual-graph, intent claiming, pull-based work). The naming "ARTEX-inspired"
is accurate and does not conflict — no rename needed.

## What ARTEX Is

### Identity

| Field | Value |
|-------|-------|
| Type | Open-source multi-agent AI pentest framework |
| Author | Autumn-27 (pseudonym) |
| License | AGPL-3.0 |
| Language | Go backend, Next.js frontend, PostgreSQL storage |
| First published | July 2026 |
| Original repo | Autumn-27/ARTEX (unavailable since 2026-10-08) |
| Active forks | BaaRai/ARTEX (~38k stars), jiwoochris/artex-global, others |
| Commercial variant | ARTEX PRO (details scarce, mentioned in FBI FLASH-20261113-001) |

### Architecture

ARTEX uses a **planner-worker** multi-agent design with two linked graphs:

1. **Asset Graph** — ground-truth inventory of discovered hosts, services,
   credentials, and relationships. Shared across all tasks.
2. **Exploration Graph** — per-task reasoning chains. Each task gets its own
   exploration graph tracking what was attempted, what succeeded, and what
   evidence was collected.

**Event loop:**
- Graph change wakes the planner
- Planner decomposes objective into intents
- Workers claim intents via lock-based mechanism (no central dispatch)
- Worker loads context from both graphs, calls LLM to choose tool
- Worker executes, writes results back to graphs
- Cycle repeats until `prove_goal` closes the task

**Tool surface:** Bash, HTTP clients, Nmap, ripgrep, curl, and extensible
tool definitions. Workers are stateless — any worker can claim any intent.

**LLM integration:** Model-agnostic. Accepts Anthropic API, OpenAI API, or
any OpenAI-compatible endpoint. No embedded model. Observed in-the-wild use
includes DeepSeek, GLM, and Grok models.

### Deployment

Single Go binary with embedded Next.js UI (via `go:embed`). PostgreSQL for
persistence. Lightweight enough to run on a single machine.

## Threat Landscape Context

CrowdStrike's December 2026 reporting ties ARTEX to real-world intrusions:

- **VAPOR PANDA** (China-nexus): ~290 organizations in ~60 countries targeted,
  9 confirmed post-exploitation intrusions. Deployed BLOODALCHEMY malware,
  credential spraying, network scanning.
- **Unattributed actor**: Data theft from South Korean financial organizations.
- **FBI FLASH-20261113-001**: Published November 13, 2026. Notes original
  repo went dark October 8, forks/ARTEX PRO still circulating.
- **CrowdStrike white paper**: Ten defensive steps against agentic offensive
  frameworks.

Key observation: every initial access vector in reported campaigns exploited
**known weaknesses** (exposed credentials, unpatched services, default configs).
ARTEX amplified speed and parallelism, not technique novelty.

## Comparison: Our Harness vs ARTEX

| Capability | Our Harness | ARTEX | Assessment |
|-----------|-------------|-------|------------|
| **C2 management** | Tuoni MCP (agents, listeners, payloads, commands) | None — calls tools directly, no persistent agent management | We have deeper C2. ARTEX assumes shell-level access or generates it per-task |
| **Coordination model** | Master-dispatched T3 threads (hub-spoke) | Pull-based intent claiming via dual-graph | ARTEX scales better. #497 adopts this pattern |
| **Technique research** | HackTricks/MITRE/LOLBins/CVE MCPs | LLM knowledge only — no structured technique databases | Our MCP stack is richer. ARTEX relies on model training data |
| **Autonomous operations** | engagement-worker skill with graph coordination | Planner-worker event loop with asset/exploration graphs | Similar concept, different implementation. ARTEX's dual-graph is cleaner |
| **Vuln research** | cve-mcp + nuclei-mcp (NVD, EPSS, exploit-db, Shodan) | No dedicated vuln research — scanning tools only | We have structured vuln intelligence. ARTEX just runs scanners |
| **Attack planning** | recon/initial-access/lateral-move skills with mode-scoped rules | LLM-driven planner decomposes objective into intents | ARTEX is more flexible. Our skills encode methodology more strictly |
| **State management** | 6 stores (Tuoni, Obsidian, Providentia, engagement YAML, git, wiki) | 2 graphs (Asset + Exploration) in PostgreSQL | ARTEX is simpler. #497 consolidates toward this |
| **Evidence collection** | Obsidian wiki + engagement state | Built-in evidence capture tied to exploration graph | ARTEX has tighter evidence-action coupling |
| **LLM integration** | Opus 4.6 primary, model-agnostic failover | Model-agnostic, any OpenAI-compatible API | Comparable. We pin to Opus for quality |
| **OPSEC controls** | Mode-scoped skills, safety gates, guard skills | Scope definition + human approval gates | Our OPSEC is deeper (credential guards, range-id guards, etc.) |
| **Persistence** | persist-swarm (dual-beacon) + engagement state | No persistence concept — ephemeral task execution | We handle real engagement lifecycle. ARTEX is task-scoped |
| **Web app testing** | web-app-recon + web-app-exploit skills | General tool execution (curl, HTTP clients) | Comparable at skill level. Our Nuclei integration is structured |

## What We Already Adopted (Epic #497)

Our epic #497 "ARTEX-inspired multi-threaded engagement architecture" already
incorporates ARTEX's most valuable patterns:

1. **Dual-graph model** — Asset Graph + Exploration Graph, implemented as
   `engagement-graph` MCP server (SQLite-backed)
2. **Pull-based work distribution** — Threads claim intents via `graph_claim`
   instead of master dispatch
3. **Planner-not-dispatcher** — Master generates intents via `graph_plan`,
   threads self-schedule
4. **Wake-on-discovery** — Findings trigger automatic replanning within 60s

Stories delivered: #501 (web-app-recon). Remaining: engagement-graph MCP,
enhanced pre-flight, thread self-scheduling, web-app-exploit.

## What We Could Still Learn

### Patterns worth adopting

1. **Exploration graph per-task isolation** — ARTEX's per-task exploration
   graphs prevent cross-contamination between parallel attack paths. Our
   current engagement state is flat. The engagement-graph MCP in #497 should
   implement per-intent exploration chains.

2. **Stagnation detection** — ARTEX's planner detects when workers are stuck
   (repeated failures, no graph changes) and pivots. Our engagement-worker
   could benefit from similar timeout-based pivot logic.

3. **Evidence-action coupling** — Every ARTEX action produces evidence tied
   to the exploration graph node. Our Obsidian narrative is looser. Tighter
   coupling would improve post-engagement reporting.

### Patterns we should NOT adopt

1. **No C2 management** — ARTEX has no concept of persistent agents, beacons,
   or listener OPSEC. Our Tuoni integration is essential and not replaceable.

2. **LLM-only technique knowledge** — ARTEX relies on model training data
   for technique selection. Our MCP research stack (HackTricks, MITRE, LOLBins,
   CVE) provides grounded, current, structured data. Keep it.

3. **Minimal OPSEC** — ARTEX has scope definition and approval gates but no
   equivalent of our credential guards, range-id guards, brute-force limits,
   or mode-scoped tool policies. Our safety harness is non-negotiable.

4. **Single-binary deployment** — ARTEX embeds everything in one Go binary.
   Our distributed spoke architecture (hub + Kali + deploybox + range) is
   necessary for operational separation. Don't collapse it.

## Availability Assessment

| Aspect | Status |
|--------|--------|
| Original repo | Unavailable since 2026-10-08 |
| Forks | Multiple active (BaaRai/ARTEX most popular) |
| ARTEX PRO | Commercial, details scarce |
| API | Model-agnostic, OpenAI-compatible endpoint |
| Integration | No MCP server, no plugin system |
| Pricing | Open source (AGPL-3.0 for forks) |

**Operational risk:** Using ARTEX or its forks directly would associate our
tooling with a framework flagged by FBI, CrowdStrike, Microsoft, and Google
as threat infrastructure. Even for authorized red-team use, the OPSEC and
reputational risk is not worth it when we already have equivalent or better
capabilities.

## Naming Conflict Assessment

Our internal epic #497 is titled "ARTEX-inspired multi-threaded engagement
architecture". This is:

- **Accurate** — we drew architectural inspiration from ARTEX's design
- **Distinct** — "inspired" clearly separates from the framework itself
- **Internal only** — epic titles don't appear in public artifacts

**Recommendation: No rename needed.** The "inspired" qualifier is sufficient.
If we reference it in public docs or PRs, use "engagement-graph architecture"
instead of "ARTEX" to avoid confusion with the threat framework.

## Recommendation

**Do not integrate ARTEX or its forks.** We already extracted the valuable
architectural patterns into epic #497. Our stack is stronger in:
- C2 management (Tuoni)
- Technique research (MCP stack)
- OPSEC controls (safety harness)
- Engagement lifecycle (persist-swarm, engagement state)

**Continue epic #497 delivery.** The remaining stories (engagement-graph MCP,
thread self-scheduling, web-app-exploit) will give us ARTEX-equivalent
autonomous coordination without the framework itself.

**Add stagnation detection** to engagement-worker skill as a follow-on
story — the one ARTEX pattern we haven't captured yet.

## Sources

- [CrowdStrike: The Rise of ARTEX](https://www.crowdstrike.com/en-us/blog/rise-of-artex-how-security-leaders-must-respond/)
- [CrowdStrike: What Is ARTEX?](https://www.crowdstrike.com/en-us/cybersecurity-101/artificial-intelligence/artex/)
- [CSA: Multi-Agent Offensive Frameworks](https://labs.cloudsecurityalliance.org/research/csa-research-note-cyberstrikeai-artex-multi-agent-offense-20/)
- [CSA: ARTEX Forks](https://labs.cloudsecurityalliance.org/research/csa-research-note-artex-agentic-pentest-frameworks-in-the-wi/)
- [Brandefense: ARTEX AI](https://brandefense.io/knowledge-hub/malware/artex/)
- [SOCRadar: ARTEX AI Pentest Tool](https://socradar.io/blog/artex-ai-pentest-tool-what-security-teams-need-to-know/)
- [Phoenix Security: ARTEX and Agentic Frameworks](https://phoenix.security/artex-agentic-offensive-frameworks-machine-speed-intrusions/)
- [Fast Company: What is ARTEX](https://www.fastcompany.com/91655107/artex-cybersecurity-explained)
- [Alpha Signal: ARTEX Autonomous Hacking Teams](https://alphasignal.ai/repo/open-source-artex-turns-ai-agents-into-autonomous-hacking-teams)
- [AI-TLDR: ARTEX Tool Profile](https://ai-tldr.dev/tools/artex/)
- [Cyllex: ARTEX Agentic Intrusion Framework](https://cyllex.io/blog/posts/artex-agentic-intrusion-framework.html)
- [Duggan: ARTEX Off the Rack](https://dugganusa.com/post/artex-off-the-rack-vapor-panda-crowdstrike)
