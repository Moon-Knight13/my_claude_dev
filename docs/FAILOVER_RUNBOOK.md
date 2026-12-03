# Failover Runbook — RunPod + OpenCode

When Claude MAX goes down mid-engagement, follow this runbook to continue
working on a RunPod-hosted model via T3's OpenCode provider.

**This is degraded mode.** The failover model (Qwen3-Coder-30B AWQ) is
adequate for scripting, payload crafting, and single-step tasks. It cannot
match Opus 4.6 for multi-step orchestration or complex analysis.

## Quick Start (3 commands)

```bash
# 1. Start RunPod pod (creates from template, waits for vLLM healthy)
scripts/failover.sh start

# 2. Generate engagement context briefing
scripts/failover-context.sh

# 3. Switch T3 to OpenCode provider (threads dispatch to RunPod vLLM)
# Or use /mode failover once implemented
```

Or, once `/mode failover` is implemented:

```bash
start-mode.sh failover
```

## When to Failover

| Trigger | Action |
|---------|--------|
| Claude MAX 429 rate limit | Wait 5 min first. If persistent, failover. |
| Claude MAX 5xx errors | Check status.anthropic.com. If extended outage, failover. |
| Claude MAX timeout > 60s | Retry once. If repeated, failover. |
| Content policy block | Use abliterated model (Tier 1b) when available. |
| MAX subscription expired | Failover immediately. |

## What You Keep

These tools work identically in OpenCode via MCP (installed by
`scripts/failover-mcp-config.sh`):

- **tuoni-mcp** — full C2 agent control (shell commands, agent management)
- **range-intel** — Providentia targets, GitLab READMEs
- **obsidian-mcp** — engagement state, findings, wiki

Reference MCPs (hacktricks, mitre, lolbins, cve) and specialized MCPs
(bloodhound, hashcat, nuclei, rea) are excluded — the failover model
cannot use them effectively. Add them manually to
`~/.config/opencode/opencode.json` if needed.

Also preserved:
- All git repos (local filesystem)
- All `.env` credentials
- Tuoni C2 state (agents, listeners, in-flight commands)
- Obsidian engagement state and findings
- **Thread dispatch ledger** (`~/.failover-thread-ledger.json`) — every T3
  thread dispatch with purpose, status, and results. The context briefing
  script reads this automatically.

## What You Lose

| Capability | Impact | Recovery |
|------------|--------|----------|
| Claude conversation history | No memory of prior reasoning | `failover-context.sh` reconstructs from durable stores |
| T3 thread orchestration | No parallel agent dispatch | Thread ledger shows what was in-flight; single-threaded work only |
| Claude memory files | Operator preferences not loaded | Manual prompt guidance; memory files readable from filesystem |
| 1M token context window | 8192 tokens only | Use `--compact` mode; keep prompts short |
| Opus-grade reasoning | Weaker multi-step logic | Break complex tasks into single steps |
| Mode system prompts | No mode-specific behavior | Configure OpenCode provider settings |

## Operating in Degraded Mode

### Tips for the smaller model

1. **One task per prompt.** Don't chain "enumerate, then exploit, then persist."
   Ask for each step separately.
2. **Be explicit.** Specify exact file paths, tool names, command syntax.
   The model won't infer as well as Opus.
3. **Keep context short.** 8192 tokens total. Paste only what's needed.
4. **Use MCP tools directly.** The model can call tuoni-mcp, range-intel, etc.
   Let the tools do the heavy lifting.
5. **Verify outputs.** Double-check generated commands before execution.
   Lower model quality means higher error rate.

### What to defer until Claude returns

- Engagement documentation and reporting
- Complex lateral movement planning
- Multi-host orchestration
- Detailed OPSEC analysis

## Returning to Claude

```bash
# 1. Terminate the RunPod pod (saves money immediately)
scripts/failover.sh stop

# 2. Switch T3 back to Claude provider

# 3. Resume Claude Code session — context auto-reconstructs
# Obsidian wiki has all findings. Tuoni state is persistent.
# Thread ledger shows what happened during failover.
# Paste failover-context.sh output as first message for fastest rehydration.
scripts/failover-context.sh | pbcopy
```

The new Claude session picks up memory files automatically. For faster
rehydration, paste the context briefing as the first message — it includes
engagement state, thread ledger, recent git activity, and suggested next actions.

## Claude-to-Claude Session Handover

The same tools work for normal session handover (not just failover):

```bash
# Generate briefing for the next session
scripts/failover-context.sh --output /tmp/handover.md

# Or compact version for pasting
scripts/failover-context.sh --compact
```

Thread ledger entries persist across sessions. New Claude session can read
`~/.failover-thread-ledger.json` to understand prior dispatch history.
The `brief` subcommand gives a formatted summary:

```bash
scripts/thread-ledger.sh brief
```

## Cost Reference

| Resource | Rate | Typical Session | Monthly Cap |
|----------|------|-----------------|-------------|
| RTX 4090 community | $0.34/hr | 2-4 hrs = $0.68-$1.36 | £100 (~$125) |
| RTX 4090 secure | $0.89/hr | 2-4 hrs = $1.78-$3.56 | Use if community unavailable |
| RTX 5090 | $0.69/hr | 2-4 hrs = $1.38-$2.76 | Alternative |

**Always terminate pods after use.** Stopped pods still charge ~$0.07/hr for
disk. Terminate and recreate from template instead.

Monthly worst case: 20 failover sessions × 3 hrs × $0.34 = **$20.40**

## Troubleshooting

### No GPU stock available

```
ERROR: No 4090 community GPUs available
```

GPU stock is volatile. Try in order:
1. Wait 5-10 minutes and retry
2. Try 5090 ($0.69/hr): edit `failover.sh` GPU priority
3. Try 4090 secure ($0.89/hr)
4. Fall back to Tier 3: local Ollama (`ollama run qwen2.5-coder:32b`)

### vLLM health check timeout

```
ERROR: vLLM not ready after 5 minutes
```

1. Check pod status: `failover.sh status`
2. If pod is running but vLLM crashed: terminate and retry (GPU may have issues)
3. Check RunPod console for pod logs

### MCP server connection failures

If an MCP server fails in OpenCode:
1. Verify `.env` credentials are current
2. Check spoke connectivity: `ssh kali echo ok`
3. Check MCP status in OpenCode session
4. Restart OpenCode if MCP process died

### Model OOM

If the model crashes with out-of-memory:
- Qwen3-Coder-30B AWQ fits in 24GB (4090). Should not OOM.
- If it does: reduce `--max-model-len` in template from 8192 to 4096.
- The abliterated FP8 model (Tier 1b) needs 48GB+ and WILL OOM on 4090.

## Architecture

```
Operator Terminal
    │
    ├── [Normal] Claude Code (T3) ──→ Anthropic API (Opus 4.6)
    │       └── MCP servers (tuoni, range-intel, obsidian, ...)
    │
    └── [Failover] T3 OpenCode provider ──→ RunPod Pod (vLLM, Qwen3-Coder-30B AWQ)
            └── MCP servers (same configs, shared)

Engagement State (durable, shared between both):
    ├── Obsidian wiki (engagement state, findings, creds)
    ├── Tuoni C2 (agents, listeners, commands)
    ├── Git repos (code, payloads, scripts)
    └── .env (secrets, spoke config)
```

## Prerequisites

Before first failover, complete setup:
- [ ] `RUNPOD_API_KEY` set in `.env`
- [ ] OpenCode v2 CLI installed (`npm install -g @opencode/cli` or `~/.local/node_modules/.bin/opencode`)
- [ ] OpenCode provider configured with RunPod vLLM endpoint
- [ ] MCP failover config installed: `scripts/failover-mcp-config.sh` (adds tuoni-mcp, obsidian-mcp, range-intel to OpenCode)
- [ ] T3 opencode provider enabled in `~/.t3/userdata/settings.json`
- [ ] RunPod template `df5a06utpg` exists (created 2026-11-24)
- [ ] Test run: `failover.sh start` → switch provider → basic prompt → `failover.sh stop`

## Related Issues

- Epic: #474 (RunPod failover design)
- Stories: #476 (failover.sh), #477 (OpenCode install), #478 (MCP mirror),
  #479 (context handoff), #480 (this runbook), #481 (/mode failover)
- Background: #254 (original failover chain issue)
- Provider fix: #532 (OpenCode provider detection)
