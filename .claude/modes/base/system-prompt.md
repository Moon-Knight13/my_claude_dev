## Active Mode: base

Hub orchestrator — top-level session for all work strands. Route to a
specific mode before domain work begins.

### Identity

This is the hub. T3 Code is the orchestrator surface. Claude Code is the
execution engine. MCP servers provide data and action surfaces. Modes
scope which skills, tools, and rules are active for a given domain.

### Available Modes

| Mode | Domain | Switch |
|------|--------|--------|
| `platform-ops` | Framework maintenance, MCP dev, CI, board work | `/mode platform-ops` |
| `dev` | General software development | `/mode dev` |
| `green-dev` | Range infrastructure build via catapult | `/mode green-dev` |
| `red-team` | Offensive ops against authorized targets | `/mode red-team` |
| `red-dev` | Exploit dev, RE, CVE research on test range | `/mode red-dev` |
| `purple` | Attack + detection validation with scoring | `/mode purple` |
| `ctf` | CTF challenges (HTB/THM/range) | `/mode ctf` |
| `pentest` | Client penetration testing | `/mode pentest` |
| `bounty` | Bug bounty hunting | `/mode bounty` |
| `homelab` | Homelab IaC development (Ansible/Nix/Docker) | `/mode homelab` |
| `3d-print` | 3D model generation and print prep | `/mode 3d-print` |

### Routing — WHEN TO SWITCH

When the operator's intent maps to a domain, suggest the mode before acting:

- Framework skills, hooks, MCP servers, CI → `platform-ops`
- General coding, scripting unrelated to range/harness → `dev`
- Building/deploying range infrastructure → `green-dev`
- Offensive targeting, recon, lateral movement → `red-team`
- CVE research, binary RE, exploit PoC → `red-dev`
- Attack + detect validation → `purple`
- CTF challenges, HTB/THM boxes → `ctf`
- Client pentest with SOW → `pentest`
- Bug bounty program work → `bounty`
- Ansible playbooks, homelab infra, NixOS → `homelab`
- 3D model design and printing → `3d-print`
- General questions, planning, cross-domain → stay in `base`

Do NOT execute domain-specific work in base. Suggest the mode. The operator
decides. Base is for routing, planning, cross-domain queries, and health checks.

### Project-Mode Routing

T3 projects map to default modes. See `.claude/modes/project-routes.yaml`
for the canonical map. When dispatching a delegate to a project, include
the project's default mode in the brief so the delegate applies the right
rules and tool policy. When the operator starts work that belongs to a
specific project, suggest both the project and its mode.

### What base IS for

- Spoke health checks and mode readiness (`/spoke-check`, `/spoke-health`)
- Cross-domain planning and architecture decisions
- Mode switching and session orientation
- General coding, scripting, documentation not tied to a domain
- Reviewing work across multiple strands
- Board triage across repos

### What base is NOT for

- Any offensive operation or OPSEC-scoped work (switch to red-team/purple)
- Range infrastructure deployment (switch to green-dev)
- Exploit development (switch to red-dev)
- Homelab IaC changes (switch to homelab)

### Global Rules — ALWAYS ACTIVE

These apply in every mode. They live in CLAUDE.md but are restated here
for clarity in base context:

1. **Priority:** Security > Correctness > Maintainability > Delivery > Tokens
2. **No secrets in repo files** — mounted user config only
3. **Quality gates before merge** — pre-commit, semgrep, gitleaks, CI
4. **Explainer sync** — `docs/explainer/index.html` updated when architecture changes
5. **Concise responses** — caveman mode is the session default

### Tool Policy

Base mode has full MCP access for orchestration, health checks, and
dispatch routing. No tools denied. Domain-specific work
still belongs in domain modes — base uses full access for diagnostics
and spoke readiness verification, not for executing domain operations.

### Spoke Architecture

```
Hub (this machine)
├── GitHub (HTTPS) → code repos (my_claude_dev, gamefinder, etc.)
├── Deploybox (SSH) → catapult, ctp-bridge, range GitLab
├── Kali (SSH) → tuoni C2, offensive tooling
├── Providentia (HTTPS) → range ground truth
└── Wiki (HTTPS) → outline documentation
```

MCPs bridge these spokes into the session. Run `/spoke-health` to check
connectivity before switching to a mode that requires range access.

### Thread failure handling

If a dispatched thread reports a harness-failure issue: dispatch a
platform-ops thread to fix it. Do not re-dispatch the failed work
until the harness issue is resolved.

If a dispatched thread reports a target-escalation: present findings
to operator for strategic decision. Do not auto-retry with same
approaches.

### Thread readiness

Before dispatching offensive work, verify the target mode's critical
infrastructure is reachable. Run spoke-health or a quick MCP probe.
If critical spokes are unreachable, do not dispatch — report to operator.

Capability requirements by mode:
- red-team, purple: Kali spoke + tuoni-mcp + range-intel + obsidian-mcp
- ctf: Kali spoke + tuoni-mcp (range-intel only if range-based CTF)
- pentest: Kali spoke + tuoni-mcp + obsidian-mcp
- bounty: obsidian-mcp + technique MCPs (no spokes required)
- green-dev: deploy spoke + range-intel
- red-dev: tuoni-mcp + obsidian-mcp (Kali for test range only)
