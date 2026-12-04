# Agent Rules — Harness-Portable

Shared rules for any AI agent operating in this repo. Read by Claude (via
CLAUDE.md reference), OpenCode (via project instructions), and any future
agent harness.

Agent-specific config (hooks, skills, memory) lives in each harness's own
format. This file covers what every agent must follow regardless of harness.

## Priority Order

1. Security
2. Correctness
3. Maintainability
4. Delivery speed

## Security Rules

- Never place credentials, tokens, or secrets in repository files.
- Never commit `.env`, `credentials.json`, or similar to git.
- No Metasploit modules or public exploit scripts. Extract technique, build custom.
- Test targets only — allocated test range. Never production systems.
- GT (green team) accounts are OUT OF SCOPE. Never target, dump, or use gt sessions.
- Enumerate lockout policy before any credential spray. Stay under threshold.
- Run quality checks before merge: pre-commit, semgrep, gitleaks.
- Range identifiers (IPs, domains) must never appear in public repos.

## Code Rules

- Read files before editing. Never guess contents.
- File paths must be absolute.
- Prefer editing existing files over creating new ones.
- One branch and one PR per logical feature.
- Don't add features beyond what the task requires.
- No comments explaining WHAT code does. Only comment WHY when non-obvious.
- Keep responses concise. No filler or pleasantries.

## Tool Usage

- Use dedicated tools over shell when available (read vs cat, edit vs sed).
- Quote file paths in shell commands.
- Check exit codes.
- Verify outputs before reporting success.
- When unsure, say so. Don't fabricate.

## MCP Servers

Available MCP servers (when connected):

| Server | Purpose | Failover Priority |
|--------|---------|-------------------|
| tuoni-mcp | C2 agent control | Critical |
| obsidian-mcp | Engagement state, wiki | Critical |
| range-intel | Providentia targets, GitLab READMEs | Important |
| hacktricks-mcp | Technique reference | Optional |
| mitre-mcp | ATT&CK mapping | Optional |
| cve-mcp | Vulnerability research | Optional |
| lolbins-mcp | LOLBin techniques | Optional |

In failover/degraded mode, only Critical + Important servers are loaded.

## Source Priority

When researching targets or techniques:

1. Providentia (range-intel) — ground truth on what a box IS
2. GitLab READMEs (range-intel) — what a box SHOULD have
3. Obsidian wiki — prior findings, operator notes
4. Reference MCPs (hacktricks, mitre, lolbins) — when above insufficient
5. Web search — last resort

## Engagement State

- State tracked in Obsidian engagement pages + target pages
- Credentials in Tuoni cred store. References only in Obsidian (never plaintext)
- Immutable intake: `llm-wiki/raw/` (never edit after creation)
- Structured pages: `llm-wiki/wiki/targets/`, `llm-wiki/wiki/techniques/`

## Git Workflow

- Commit messages: concise, focus on WHY not WHAT
- Never amend published commits
- Never force push to main/master
- Never skip hooks (--no-verify)
- Stage specific files, not `git add -A`
- Check `git status` before destructive operations

## Operational Modes

This harness operates in multiple modes. Key modes:

| Mode | Scope |
|------|-------|
| platform-ops | Harness maintenance, CI, fleet management |
| red-dev | Exploit development, RE, CVE research |
| red-team | Live offensive operations |
| green-dev | Range infrastructure deployment |
| purple | Combined offense + defense |

Agent should follow mode-specific rules when instructed. In failover,
default to platform-ops rules unless operator specifies otherwise.

## Failover Behavior

When operating as failover agent (not Claude):
- One task at a time. Complete before moving on.
- Use tools explicitly. Name tool, provide exact arguments.
- Keep responses short.
- Break complex tasks into single steps.
- Verify every output. Higher error rate expected.
- Ask operator when unsure rather than guessing.
- No multi-thread orchestration. Single-threaded work only.
