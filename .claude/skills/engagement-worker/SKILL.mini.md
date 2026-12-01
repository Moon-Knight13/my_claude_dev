<!-- Mini variant for subagent dispatch. Full version: SKILL.md -->
---
name: engagement-worker
description: "Thread self-scheduling worker for graph-coordinated engagements. Claims intents, executes skills, writes findings, loops."
modes: [red-team, purple, ctf, pentest]
---

# Engagement Worker (Mini)

## Loop

1. `graph_claim(engagement_id, worker_id)` → intent or null
2. If null: check exit conditions (no work + no active workers = exit)
3. Execute intent via mapped skill (see technique table)
4. `graph_write(engagement_id, intent_id, findings)` → triggers master replan
5. Also write to Obsidian via `/log-finding`
6. GOTO 1

## Technique Map

`recon` → recon, `web-app-recon` → web-app-recon, `initial-access` → initial-access,
`web-app-exploit` → web-app-exploit, `persist-swarm` → persist-swarm,
`discovery` → discovery, `cred-harvest` → cred-harvest, `lateral-move` → lateral-move,
`flag-hunt` → flag-hunt. Unmapped techniques: execute inline with MCP tools.

## Per-Intent Protocol

1. Read intent detail + prior findings on target
2. Respect OPSEC constraints from intent
3. Execute skill, include `follow_up_intents` in graph_write data
4. Dual write: graph (coordination) + Obsidian (narrative)

## Exit Conditions

- `graph_claim` returns null 3 consecutive times with 30s waits
- No other intents in `claimed` status
- Write summary finding before exit

## Master Role

Master wakes on `graph_write` notification → reads findings → `graph_plan` follow-ups.
Workers pick up new intents automatically. Master plans, never dispatches.

## Error Handling

Skill fails → write `intent_status: failed`, claim next. MCP unreachable → 3 retries then exit.
Stale claims (>30min) → master resets to pending.
