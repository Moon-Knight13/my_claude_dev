---
name: range-cred-guard
description: "Guard skill: enforces credential safety for range services (Nexus, GitLab, Providentia). Threads never auth directly — Ansible vault for deploy, operator scripts for uploads. Invoke before any Nexus operation, range API call, or deploy touching credentials."
modes: [red-dev, green-dev, red-team, purple]
---

# Range Credential Guard

## Rule

**Threads NEVER authenticate directly to range services.**

Range infrastructure (Nexus, GitLab, Providentia, Tuoni) uses shared
credentials. Direct authentication from threads risks credential exposure in
model context, audit gaps, and accidental credential rotation.

## When this fires

- Before any Nexus operation (read, upload, deploy referencing artifacts)
- Before any range API call that could carry credentials
- Before any deploy that touches credential configuration
- When `request_secret` is called for range service credentials
- Mention of `curl -u`, `Private-Token`, `--upload-file` targeting range hosts

## Allowed credential patterns

| Pattern | Why safe |
|---------|----------|
| `ctp-bridge` commands | Vault-managed internally, credentials never in model context |
| `ssh deploybox` | Vault-managed, agent forwarding |
| `ansible-playbook` with `--vault-password-file` | Credentials stay in vault, decrypted only at deploy time |
| Ansible vault vars (`~/.vault/vlt` on deploybox) | Encrypted at rest, decrypted by Ansible only |
| MCP tools (`range-intel`, `tuoni-mcp`) | Auth handled by MCP server config, never in prompts |
| Anonymous Nexus reads (`curl -s https://repo.crp.cr14.net/...`) | No auth needed for public artifacts |

## Blocked patterns

| Pattern | Why blocked |
|---------|-------------|
| `curl -u <user>:<pass> repo.crp.cr14.net` | Direct auth exposes credentials in model context |
| `curl --upload-file ... repo.crp.cr14.net` | Nexus uploads are operator-only |
| `curl -H "Private-Token: ..." git.crp.cr14.net` | GitLab token in model context |
| `request_secret` for Nexus/GitLab/Providentia creds | Credentials must not enter model context |
| Hardcoded credentials in scripts or config files | Use vault references instead |
| `wget --user`/`wget --password` to range hosts | Same as curl -u |

## Operator-only operations

These operations require the operator to execute directly:

1. **Nexus upload** — artifacts, containers, raw files
2. **GitLab API writes** — beyond what gitlab-write-guard allows
3. **Credential rotation** — Nexus, GitLab, Providentia, Tuoni
4. **Vault secret updates** — `ansible-vault edit`

### Staging script template

When a thread needs an upload or credentialed operation, produce a script
for the operator:

```bash
#!/usr/bin/env bash
# Operator-run: <description of what this does>
# Thread produced this script. Operator reviews and executes.
# Credentials: sourced from vault, never hardcoded.
set -euo pipefail

# Operator: set credentials from vault before running
# source ~/.vault/nexus-creds.sh  # or ansible-vault view

echo "=== Pre-flight ==="
# Verify target is reachable
curl -sf "https://repo.crp.cr14.net/service/rest/v1/status" || { echo "Nexus unreachable"; exit 1; }

echo "=== Execute ==="
# <operation here — operator fills in credentials>

echo "=== Verify ==="
# <verification step>
```

## Enforcement layers

This skill works with two other enforcement mechanisms:

1. **Hook enforcement** — `scripts/hooks/cred-guard.sh` (PreToolUse on Bash)
   blocks pattern-matched credential usage at the tool level. Cannot be bypassed.
2. **Mode rules** — `### Credential Safety` section in each mode's system-prompt.md
   provides advisory guidance that shapes model behavior before hooks fire.
3. **This skill** — procedural guidance for credential-adjacent operations.
   Invoked before operations, provides the "how to do it safely" path.

## What to flag

- Any attempt to pass credentials via environment variables in Bash commands
- Scripts that embed range hostnames with authentication parameters
- `request_secret` calls where the label mentions Nexus, GitLab, Providentia, or range
- Deploy playbooks that reference credentials outside Ansible vault
- Any workaround that routes around ctp-bridge for catapult operations
