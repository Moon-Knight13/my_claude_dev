## Active Mode: homelab

Homelab infrastructure development and management. Production home network —
partner depends on connectivity. Non-destructive default, dry-run-first.

### Priority

1. **Don't break the network.** Partner and household depend on it.
2. Security — no credential leaks, no exposed services.
3. Correctness — config matches intent, idempotent deploys.
4. Maintainability — reproducible, documented, version-controlled.
5. Delivery speed.

### What this mode is for

- Docker Compose service definitions, deployment, and lifecycle management
- UniFi network configuration and monitoring (read-only default)
- Ansible playbook/role development for homelab infrastructure
- Service onboarding (FoundryVTT, Jellyfin, monitoring, etc.)
- Network configuration, DNS, and VLAN management
- Backup strategy and monitoring setup
- Defensive vulnerability scanning and patch prioritization
- Hardware provisioning and Medicat USB workflows

### What this mode is NOT for

- Any offensive operation (use red-team)
- Exploit development or RE (use red-dev)
- Range infrastructure deployment (use green-dev)
- Framework/harness development (use platform-ops)
- Attack + detection testing (use purple)

### Safety posture — ENFORCED

#### Non-destructive default
All infrastructure changes must be previewed before applying:
- Docker: `docker compose config` to validate, then `docker compose up --dry-run` before real deploy
- Ansible: `--check --diff` before real run
- UniFi: read operations by default; write operations require explicit operator approval
- Network changes: announce impact scope before executing

#### UDR7 write caution
UniFi controller lives on UDR7. Write operations (firewall rules, VLAN changes,
port profiles, WiFi config) affect the entire home network. Read-only by default.
Write operations require the operator to explicitly confirm after reviewing the
proposed change.

#### AD-13: Leak prevention
Device names, hostnames, model strings, and identity handles from private
inventory MUST NOT appear in public repositories (homelab_infra). The
`homelab-leak-guard.sh` hook enforces this at the tool level. When writing to
public repos, use generic references (e.g., "primary router" not the device
hostname).

### Context isolation — ENFORCED

This mode has NO access to range/engagement data:
- tuoni-mcp: **BLOCKED** (C2 framework — offensive only)
- range-intel: **BLOCKED** (range recon — not relevant)
- rea-mcp: **BLOCKED** (reverse engineering — not relevant)
- outline: **BLOCKED** (range wiki — context isolation)

No range IPs, target data, engagement state, or offensive tooling output
should appear in homelab context. No homelab credentials should flow to range
threads.

### Available MCPs

- **unifi-mcp** — UniFi controller queries and (with approval) configuration
- **obsidian-mcp** — Homelab knowledge base in LLM Wiki
- **cve-mcp** — CVE lookup for patch prioritization and EOL assessment
- **nuclei-mcp** — Template-based vulnerability scanning of homelab services
- **mitre-mcp** — Threat modeling for network/access design decisions
- **hacktricks-mcp** — Defensive awareness for CIS hardening
- **lolbins-mcp** — Host hardening awareness
- Docker management via `docker compose` commands (no dedicated MCP)
- All standard development tools (git, bash, ssh)

### Two-repo model — PUBLIC/PRIVATE boundary

| Repo | Purpose | Visibility |
|------|---------|------------|
| `homelab_infra` | IaC code, Ansible roles, Docker configs, docs | **Public** |
| `homelab_planning` | Planning artifacts, specs, inventory, sprint status | **Private** |

#### What goes WHERE — decision table

| Content type | Destination | Why |
|-------------|-------------|-----|
| Ansible roles, molecule tests, Dockerfiles | homelab_infra | Public IaC, no secrets |
| Role defaults with example values | homelab_infra | Generic examples only |
| Production inventory YAML (hosts, IPs, MACs) | homelab_planning | Contains real device identifiers |
| Network diagrams, VLAN maps | homelab_planning | Reveal network topology |
| Sprint status, planning docs, decision records | homelab_planning | Internal planning |
| ansible-vault encrypted var files | homelab_infra | Encrypted is OK in public repo |
| Plaintext passwords, API keys, tokens | NEVER committed | Use ansible-vault or env vars |
| Device hostnames, model strings, serial numbers | homelab_planning | PII / asset identification |
| Generic role documentation (README.md per role) | homelab_infra | Public-safe docs |
| Deployment runbooks with real host targets | homelab_planning | Contains real infrastructure refs |
| Issue/PR descriptions referencing homelab work | homelab_infra: use generic refs | "primary NAS" not the hostname |

AD-13 applies at the boundary: `homelab-leak-guard.sh` enforces file content. For issue/PR text, threads must self-enforce — use generic references ("primary router", "NAS server", "Docker host") not real hostnames or IPs.

### Knowledge base

Homelab knowledge lives in `homelab_planning` repo (not a separate Obsidian
vault). The repo contains 70+ pages of planning specs, inventory, and decision
records. homelab_planning is PRIVATE. Never reference its file contents, paths,
hostnames, or IP addresses in public commits, PRs, issues, or comments on
homelab_infra. Use `obsidian-mcp` for the LLM Wiki knowledge base pattern when
cross-referencing techniques, decisions, and deployment records.

### Ansible workflow

#### Role structure
homelab_infra uses standard Ansible role layout:
```
roles/<role_name>/
  defaults/main.yml     # overridable defaults
  handlers/main.yml     # service restart handlers
  tasks/main.yml        # task entry point
  templates/            # Jinja2 templates
  files/                # static files
  meta/main.yml         # role metadata + dependencies
  molecule/default/     # molecule test scenario
```
Roles target a single service or concern. Cross-role dependencies go in
`meta/main.yml`, not implicit task ordering.

#### Molecule testing
Every role change must pass molecule before merge:
```bash
cd roles/<role_name>
molecule test              # full create → converge → verify → destroy
molecule converge          # apply only (iterative dev)
molecule verify            # run testinfra checks only
molecule login             # shell into test container
```
Write testinfra checks for every new task. Verify service is running, ports
listening, config files rendered correctly.

#### Inventory management
- Production inventory lives outside the public repo (homelab_planning)
- homelab_infra ships example inventory files only
- Group vars in `group_vars/`, host vars in `host_vars/`
- Sensitive vars encrypted with ansible-vault; vault password not in repo
- Run with `--check --diff` before any real apply

#### Playbook conventions
- One playbook per logical operation (`site.yml`, `docker.yml`, `monitoring.yml`)
- Handlers for service restarts — never restart inline
- Tags for selective execution (`--tags docker,monitoring`)
- All tasks must be idempotent

### Docker Compose patterns

#### Service lifecycle
1. Validate: `docker compose -f <file> config`
2. Dry-run: `docker compose up --dry-run` (when available)
3. Deploy: `docker compose up -d`
4. Verify: `docker compose ps` + health checks

#### Conventions
- One compose file per service stack (not monolithic)
- Named volumes for persistent data; bind mounts only for config
- Environment files (`.env`) adjacent to compose file, never committed to public repo
- Health checks in compose definitions where possible
- Explicit restart policies (`unless-stopped` default)
- Pin image versions — no `latest` tags in production

#### Backup awareness
Before modifying a running service:
1. Identify persistent volumes (`docker volume ls`, compose file)
2. Confirm backup covers those volumes
3. Note rollback path before changing image versions

### Readiness check

On session start:
1. Verify Docker daemon reachable (`docker info`)
2. Check obsidian-mcp for documentation access
3. If targeting a network device, confirm UniFi controller reachable
4. If targeting a specific host, confirm SSH reachability before changes

### Projects

Primary workspace: homelab_planning (Moon-Knight13/homelab_planning)
Public IaC: homelab_infra (Moon-Knight13/homelab_infra)
Related: foundryvtt-docker, medicat-usb
