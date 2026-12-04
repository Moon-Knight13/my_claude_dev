# Design: Provider-Agnostic Harness Index

**Epic:** #555
**Status:** Design
**Author:** MoonKnight13 + Claude Opus 4.6
**Date:** 2026-12-04

## 1. Problem Statement

This harness (my_claude_dev) is tightly coupled to Claude Code. CLAUDE.md,
`.claude/modes/`, `.claude/hooks/`, `.claude/skills/` are all Claude-specific
formats. When a different model drives the harness (local Ollama via OpenCode,
Cursor, aider), it runs naked — no modes, no safety gates, no skills.

As of 2026-12-04, local model dispatch via T3 `delegate_task` targeting
`local/local/failover-coder` through the MCP bridge proxy is proven working.
But the local model operates outside the safety harness entirely.

**Goal:** Any model that drives this harness gets identical security gates,
modes, tool policies, and operational logic. Enforcement is external to the
model, not prompt-dependent.

## 2. Design Principles

1. **Single source of truth** — one canonical definition, compiled to N formats.
2. **Hard gates external** — deterministic enforcement at MCP proxy layer, not in prompts.
3. **Soft rules in prompts** — behavioral guidance (source priority, OPSEC rules) stays in
   system prompts, compiled per-harness.
4. **Incremental adoption** — start with Claude + OpenCode. Add targets later.
5. **Round-trip validation** — compiled output must match current state exactly.

## 3. Architecture

### 3.1 Compilation Pipeline

```
harness/index.yaml (source of truth)
        |
   harness-compile <target> [--mode <mode>]
        |
   +----+----------+-------------+
   claude          opencode      cursor/aider
   CLAUDE.md       AGENTS.md     .cursorrules
   .claude/modes/* opencode.json instructions.md
   .claude/hooks/*
   .claude/skills/*
```

### 3.2 Enforcement Architecture

```
Any Model --> Any Harness --> MCP Proxy --> MCP Servers
                               |
                          reads active mode
                          enforces tools.yaml deny
                          logs calls to JSONL
                          blocks secrets in args
```

Claude Code hooks become defense-in-depth (secondary), not primary gate.

### 3.3 Enforcement Classification

| Gate                  | Current         | Target          | Priority |
|-----------------------|-----------------|-----------------|----------|
| Tool deny (per-mode)  | Hook (Claude)   | MCP proxy       | P0       |
| Secret scan           | Hook (Claude)   | MCP proxy + pre-commit | P0 |
| Skill filter          | Hook (Claude)   | MCP proxy       | P1       |
| Audit trail           | Hook (Claude)   | MCP proxy logging | P1     |
| CTP bridge gate       | Hook (Claude)   | MCP proxy       | P2       |
| Mode switching        | .active-mode    | Proxy state file | P1      |

## 4. Index Schema

### 4.1 Directory Layout

```
harness/
  index.yaml                    # Master index
  rules/
    global.md                   # From AGENT_RULES.md
    offensive-base.md           # From shared-rules.md
    glossary.md                 # From GLOSSARY.md
  modes/
    <mode>/
      prompt.md                 # Behavioral system prompt (universal)
      tools.yaml                # Tool deny patterns
      meta.yaml                 # Metadata, skill filter, readiness checks
  skills/
    <skill>/
      procedure.md              # Skill instructions (universal)
      meta.yaml                 # name, description, modes, triggers
  hooks/
    definitions.yaml            # Hook semantics (harness-neutral)
    claude/                     # Claude Code implementations (bash)
  mcp/
    servers.yaml                # MCP server catalog
    profiles.yaml               # Named server groups per mode
  targets/
    claude/
      additions.md              # Claude-specific CLAUDE.md sections
      hooks.json                # Hook registration template
    opencode/
      template.md.j2            # AGENTS.md Jinja2 template
    cursor/
      template.md.j2            # .cursorrules template
```

### 4.2 index.yaml

```yaml
version: "1.0"
name: my_claude_dev

priority_order:
  - security
  - correctness
  - maintainability
  - delivery_speed
  - token_efficiency

global_rules: rules/global.md
glossary: rules/glossary.md

modes:
  base:           { dir: modes/base,           selectable: true }
  platform-ops:   { dir: modes/platform-ops,   selectable: true }
  red-team:       { dir: modes/red-team,       selectable: true, inherits: offensive-base }
  red-dev:        { dir: modes/red-dev,        selectable: true, inherits: offensive-base }
  purple:         { dir: modes/purple,         selectable: true, inherits: offensive-base }
  green-dev:      { dir: modes/green-dev,      selectable: true }
  dev:            { dir: modes/dev,            selectable: true }
  homelab:        { dir: modes/homelab,        selectable: true }
  3d-print:       { dir: modes/3d-print,       selectable: true }
  ctf:            { dir: modes/ctf,            selectable: true, inherits: offensive-base }
  pentest:        { dir: modes/pentest,        selectable: true, inherits: offensive-base }
  bounty:         { dir: modes/bounty,         selectable: true, inherits: offensive-base }
  offensive-base: { dir: modes/offensive-base, selectable: false }

project_routes: modes/project-routes.yaml
mcp_servers: mcp/servers.yaml
mcp_profiles: mcp/profiles.yaml

harness_targets: [claude, opencode, cursor, aider]
```

### 4.3 Mode meta.yaml

```yaml
name: red-team
description: "Offensive operations against authorized targets"
inherits: offensive-base
selectable: true

readiness_check:
  required:
    - { mcp: tuoni-mcp, probe: tuoni_agents_list }
    - { mcp: range-intel, probe: range_targets_summary }
    - { mcp: obsidian-mcp, probe: obsidian_list_vaults }
  optional:
    - { spoke: kali, check: "ssh kali echo ok" }

skill_filter:
  allow: [recon, initial-access, persist-swarm, lateral-move, cred-harvest,
          discovery, engagement-state, flag-hunt, lolbins, technique-scoring,
          note-search, pre-engagement-cache, providentia-tracker,
          opsec-cred-spray, opsec-exploit-hygiene, reverse-engineering]
  block_patterns: ["bmad-*"]

mcp_profile: offensive
```

### 4.4 Hook definitions.yaml

Harness-neutral semantic definitions. Each harness compiler maps these to its
enforcement mechanism (Claude hooks, MCP proxy rules, instruction text).

```yaml
hooks:
  mode_tool_gate:
    event: before_tool_call
    purpose: Deny MCP tools not permitted in active mode
    enforcement: deterministic
    fail_mode: closed
    policy_source: modes/<active_mode>/tools.yaml

  secret_scan:
    event: before_prompt
    purpose: Block prompts containing secrets
    enforcement: deterministic
    fail_mode: closed

  skill_mode_gate:
    event: before_skill_invoke
    purpose: Deny skills outside active mode filter
    enforcement: deterministic
    fail_mode: closed

  audit_trail:
    event: before_tool_call
    purpose: Log all tool calls
    enforcement: logging_only
```

### 4.5 MCP servers.yaml

```yaml
servers:
  tuoni-mcp:
    command: "{PROJECT_DIR}/scripts/mcp-wrapper.sh"
    args: ["{PYTHON_CMD}", "-m", "tuoni_mcp"]
    env:
      TUONI_VERIFY_TLS: "false"
    criticality: critical

  obsidian-mcp:
    command: "{PROJECT_DIR}/scripts/mcp-wrapper.sh"
    args: ["npx", "-y", "obsidian-mcp@2.0.1", "serve", "--vault",
           "my_notes={VAULT_PATH}"]
    criticality: critical

  range-intel:
    command: "{PROJECT_DIR}/scripts/mcp-wrapper.sh"
    args: ["{PYTHON_CMD}", "-m", "range_intel.server"]
    criticality: important
    # ... remaining servers

profiles:
  critical: [tuoni-mcp, obsidian-mcp]
  offensive: [tuoni-mcp, obsidian-mcp, range-intel, hacktricks-mcp,
              mitre-mcp, lolbins-mcp, cve-mcp, nuclei-mcp, bloodhound-mcp,
              hashcat-mcp]
  full: all
```

## 5. Compiler Design

### 5.1 Command Interface

```bash
harness-compile <target> [--mode <mode>] [--dry-run] [--diff]
harness-validate [--diff]
```

### 5.2 Target: claude

Produces full Claude Code artifact set:
- CLAUDE.md from `rules/global.md` + `targets/claude/additions.md`
- `.claude/modes/*/system-prompt.md` from `modes/*/prompt.md`
- `.claude/modes/*/settings.json` from `modes/*/meta.yaml`
- `.claude/modes/*/tool-policy.yaml` from `modes/*/tools.yaml`
- `.claude/hooks/*` from `hooks/claude/`
- `.claude/skills/*/SKILL.md` from `skills/*/procedure.md` + `meta.yaml`

### 5.3 Target: opencode

Single AGENTS.md composed from:
- `rules/global.md` (security, code, tool rules)
- Active mode `prompt.md` (baked in at compile time)
- Inherited rules (offensive-base.md if applicable)
- Tool deny list formatted as behavioral text
- Skill procedures embedded as reference sections
- MCP config from `mcp/servers.yaml` filtered to mode profile

Also produces `opencode.json` and `mcp-failover.json`.

### 5.4 Target: cursor

Single `.cursorrules` from `rules/global.md` + mode prompt. Shorter format —
skill procedures omitted (no invocation mechanism). Tool denies as behavioral text.

### 5.5 Implementation

Python script (~300 lines). Dependencies: PyYAML, Jinja2.

```
scripts/harness-compile.py
templates/
  claude/CLAUDE.md.j2
  claude/settings.json.j2
  claude/SKILL.md.j2
  opencode/AGENTS.md.j2
  cursor/cursorrules.j2
```

### 5.6 Drift Detection

`harness-validate` compares compiled output against current files. Pre-commit
hook runs it. CI check ensures index stays in sync.

## 6. MCP Proxy Gate (Phase 3)

Generalize `ollama-tool-proxy.py` into universal MCP enforcement layer.

### 6.1 Capabilities

- Read active mode from state file (`.active-mode` or equivalent)
- Load `modes/<mode>/tools.yaml` deny list
- Block denied tool calls with structured error response
- Log all tool calls to JSONL audit trail
- Scan tool arguments for secrets (regex patterns)
- Mode-scoped MCP server loading (only connect servers in mode's profile)

### 6.2 Integration

All harnesses configured to route MCP through proxy:
- Claude Code: `.mcp.json` points to proxy, proxy connects to real servers
- OpenCode: `mcp-failover.json` points to proxy
- Direct API: proxy exposes same MCP stdio protocol

### 6.3 State Management

```
~/.harness/
  active-mode          # Current mode name
  audit/
    tool-calls.jsonl   # Structured audit log
```

## 7. Gap Analysis

### Hard vs Soft Enforcement

| Enforcement | Claude Code | OpenCode (Phase 2) | OpenCode (Phase 3) |
|-------------|-------------|---------------------|---------------------|
| Tool deny   | Hook (hard) | Prompt (soft)       | Proxy (hard)        |
| Secret scan | Hook (hard) | Prompt (soft)       | Proxy (hard)        |
| Skill filter| Hook (hard) | Prompt (soft)       | Proxy (hard)        |
| Audit trail | Hook (hard) | None                | Proxy (hard)        |
| Mode switch | State file  | Recompile           | Proxy state         |

Phase 2 accepts soft enforcement for failover. Phase 3 closes the gap.

### Not Portable (Accept)

- Thread dispatch orchestration (Claude Code + T3 only)
- Session-end hooks (Claude Code only)
- Interactive mode switching within session (recompile for others)
- Memory system (Claude Code only; Obsidian is universal alternative)

## 8. Implementation Plan

### Phase 0: Validate (1 story)
- Convert platform-ops mode to index format
- Verify `harness-compile claude` reproduces identical output
- **Issue:** #555-P0

### Phase 1: Index + Claude Compiler (3 stories)
1. Extract universal content into `harness/` directory
2. Convert all 13 modes to index format
3. Build `harness-compile.py` + `harness-validate` + pre-commit
- **Acceptance:** `harness-compile claude && git diff` = zero diff

### Phase 2: OpenCode Compiler (2 stories)
4. AGENTS.md compiler with mode baking
5. MCP config compiler from servers.yaml
- **Acceptance:** `delegate_task` to local model with compiled AGENTS.md, model follows mode rules

### Phase 3: MCP Proxy Gate (2 stories)
6. Generic MCP gate proxy (extend ollama-tool-proxy.py)
7. Integration: all harnesses route through proxy
- **Acceptance:** denied tool call returns error, audit log populated

### Phase 4: Additional Targets (as needed)
8. Cursor compiler
9. Aider compiler

## 9. Dependencies

- #474 (failover epic) — Phase 2 builds on failover infrastructure
- #551 (MCP bridge) — shipped, proxy foundation exists
- #534 (local Ollama tier) — runtime for Phase 2 testing

## 10. Risks

| Risk | Mitigation |
|------|-----------|
| Compiler adds maintenance burden | harness-validate in pre-commit catches drift automatically |
| MCP proxy adds latency | Benchmark. Current proxy adds <50ms per call |
| Small models ignore prompt rules | Phase 3 proxy makes this moot — enforcement is external |
| Index schema changes break compilers | Version field in index.yaml, compiler validates version |
