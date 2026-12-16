---
name: plugin-audit
description: "Audit and validate harness plugins: skills, hooks, modes, MCP servers, scheduled tasks. Checks structural validity, security, cross-references, and prompt quality. Use when operator says 'audit plugins', 'validate harness', 'check skills', 'plugin health', or before major harness changes."
modes: [platform-ops, base]
---

# Plugin Audit

Validate all harness plugin components for structural integrity, security,
and cross-reference consistency.

## Procedure

### Step 1: Run structural audit script

Execute the mechanical validation first:

```bash
bash "$CLAUDE_PROJECT_DIR/scripts/audit-plugins.sh"
```

Capture and report all FAIL and WARN lines.

### Step 2: Semantic skill review

For each skill in `.claude/skills/*/SKILL.md`, check:

1. **Description quality** — description should clearly state trigger conditions.
   Bad: "Does recon." Good: "Phase-based reconnaissance. Use when operator says 'recon' or starts an engagement."

2. **Procedure completeness** — skill should have actionable steps, not vague guidance.
   Each step should be an imperative instruction the model can follow.

3. **Mode scoping** — skills with `modes:` should only be available in modes where
   their required MCP servers are allowed by tool-policy.yaml.

4. **MCP dependency** — if a skill references an MCP tool (`mcp__*`), that MCP must
   be accessible in every mode the skill declares.

5. **Stale references** — check for references to removed files, renamed scripts,
   or deprecated MCP servers.

6. **Mini variant sync** — if `SKILL.mini.md` exists, it should cover the same
   procedure as `SKILL.md` (compressed, not diverged).

### Step 3: Hook safety review

For each hook in `scripts/hooks/` and `.claude/hooks/`:

1. **Exit protocol** — hooks MUST follow the exit code contract:
   - `0` + JSON deny output = blocked
   - `0` + no output = no opinion (allow)
   - `2` = block (error / fail-closed)
   Hooks that exit non-zero on success will break tool execution.

2. **Fail-closed** — `trap 'exit 2' ERR` or equivalent must be present.
   A hook that silently passes on error is a security gap.

3. **Mode scoping** — hooks that check `.active-mode` should handle missing
   mode file gracefully (default to most restrictive).

4. **Input validation** — hooks receiving JSON on stdin should validate structure
   before extracting fields.

5. **No secrets** — no hardcoded tokens, passwords, hostnames, or range identifiers.

### Step 4: Mode consistency review

For each mode in `.claude/modes/*/`:

1. **System prompt accuracy** — does it describe capabilities the mode actually has?
   Cross-check "Available tools" section against `tool-policy.yaml` deny list.

2. **Tool policy completeness** — every MCP pattern in deny should use glob
   (`mcp__name__*`), not individual tool names (too fragile).

3. **Settings coherence** — `settings.json` `_mode` field matches directory name.

### Step 5: Scheduled task prompt review

List scheduled tasks (if T3 tools available):

```
list_scheduled_tasks
```

For each task prompt, check:

1. **No PII** — no email addresses, real names, or personal identifiers in prompts.
2. **No stale references** — prompts reference skills/modes/files that still exist.
3. **Scope accuracy** — task description matches what prompt actually does.
4. **Mode safety** — prompts that run operations specify the correct mode.

### Step 6: Cross-reference matrix

Build and verify:

| Source | Target | Check |
|--------|--------|-------|
| settings.json hooks | scripts/hooks/, .claude/hooks/ | File exists, executable |
| skill `modes:` field | .claude/modes/ directories | Mode exists |
| skill MCP references | mode tool-policy deny lists | MCP accessible in declared modes |
| mode system-prompt skill mentions | .claude/skills/ | Skill exists |
| hook mode checks | .claude/modes/ directories | Mode names valid |

### Step 7: Report

Output findings in severity order:

- **CRITICAL** — security (secrets, missing fail-closed, PII in prompts)
- **ERROR** — broken references (missing files, invalid modes, denied MCP)
- **WARNING** — quality (vague descriptions, missing tests, stale docs)

Format each finding as:
```
[SEVERITY] component:name — description
```

If the structural script passed clean, focus the report on semantic findings.
If it found failures, those take priority.
