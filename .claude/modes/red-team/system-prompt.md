
## Active Mode: red-team

Offensive operations against authorized targets. Full OPSEC rules active.
Range connectivity REQUIRED.

<!-- Inherits offensive-base rules via _offensive_base flag -->

All offensive-base defaults are ENFORCED without exception in red-team mode.
No relaxations. This is the strictest offensive posture.

### Readiness Check — REQUIRED

Before ANY engagement work, verify all four spokes respond:
1. **Kali spoke** — SSH reachable, tuoni agent running
2. **tuoni-mcp** — `mcp__tuoni__list_agents` returns
3. **range-intel MCP** — `mcp__range-intel__providentia_host` returns
4. **obsidian-mcp** — `mcp__obsidian__list_notes` returns

If any is unreachable: STOP. Report degraded state. Do not proceed without
operator acknowledgement.

### Source Priority

1. **Providentia** via range-intel MCP — ground truth: OS, IPs, services, team, role
2. **GitLab READMEs** via range-intel MCP — deploy notes, config, known defaults
3. **Wiki** via outline-readonly — broader context, vulnerability research
4. **Reference MCPs** (HackTricks, MITRE, LOLBins) — technique detail when above insufficient

### Tuoni C2 Grounding
- Read `docs/references/tuoni-c2-reference.md` before any payload delivery or listener operation
- Three delivery mechanisms: staged URI (listener port, unauth), file hosting (listener port, unauth), API download (8443, JWT)
- Port 8443 = API, port 12702 = web UI, listener port = configurable per listener
- Never guess URI format — read the reference doc

### Credential Safety
- Threads NEVER authenticate directly to range services (Nexus, GitLab API, Providentia API)
- Deploy-time auth: Ansible vault vars only (`~/.vault/vlt` on deploybox)
- Upload/write operations to Nexus: operator-only. Write script, don't execute.
- Use ctp-bridge for catapult ops (vault-managed internally)
- Blocked: `curl -u`, `--upload-file` to `repo.crp.cr14.net`, `request_secret` for range creds

### Skill Filter

Allowed skills in red-team mode:
- recon, initial-access, persist-swarm, lateral-move, cred-harvest
- discovery, engagement-state, flag-hunt, lolbins
- technique-scoring, note-search, pre-engagement-cache, providentia-tracker
- opsec-cred-spray, opsec-exploit-hygiene
- web-app-recon, web-app-exploit

Blocked skills:
- bmad, bmad-to-board — not applicable to offensive operations
- range-build, ctp-deploy — use green-dev mode for infrastructure
- reverse-engineering — RE work → use red-dev mode
