# GitHub Portfolio Tidy-Up Plan

**Date:** 2026-11-21
**Account:** Moon-Knight13
**Public repos:** 24 | **Private repos:** 20 | **Forks:** 8
**Currently pinned:** `claude_template_repo` (only one)
**Profile README:** None exists
**Topics/tags:** Zero on any repo
**Bio:** "My personal GitHub for coding projects, AI, Automation, Cyber Security and Ethical hacking."

---

## Repo Inventory

### Public — Original (16)

| Repo | Language | Description | README | Last Push | Portfolio Value |
|------|----------|-------------|--------|-----------|-----------------|
| `my_claude_dev` | Shell | "My Claude Dev Template" | 14KB | 2026-11-21 | **HIGH** — flagship AI/automation project |
| `claude_template_repo` | Shell | Template for Claude Code CLI | 6KB | 2026-11-21 | **HIGH** — reusable template, 1 star |
| `azure-dev-harness` | Shell | (empty desc) | 6KB | 2026-11-21 | **HIGH** — cloud DevOps skills |
| `medicat-usb` | Shell | MediCat USB rescue stick builder | 6KB | 2026-11-21 | **MEDIUM** — practical utility |
| `foundry-gm-claude-plugin` | Shell | Claude Code plugin for FoundryVTT | 3KB | 2026-11-21 | **MEDIUM** — niche but creative |
| `homelab_infra` | Shell | Automated homelab deployment | 8KB | 2026-11-21 | **HIGH** — IaC/automation skills |
| `foundryvtt-docker` | JavaScript | Containerized FoundryVTT server | 9KB | 2026-11-20 | **MEDIUM** — Docker skills |
| `project_dungeon` | Shell | Agentic coding upskilling project | 8KB | 2026-11-21 | **LOW** — learning diary, not demonstrable |
| `devops-capstone-project` | Python | (empty desc) | 6KB | 2026-06-20 | **MEDIUM** — 30 commits, shows DevOps pipeline |
| `ci-cd-final-project` | Python | "Final project for CI/CD Course" | 1KB | 2026-05-29 | **MEDIUM** — CI/CD skills |
| `tdd-bdd-final-project` | Python | IBM TDD/BDD final project | 2KB | 2026-03-20 | **MEDIUM** — testing methodology |
| `M5_Projects` | Python | M5 course tasks | 47KB | 2025-01-30 | **LOW** — catch-all, unfocused |
| `todo_project` | Python | (empty desc) | 98B | 2025-01-25 | **LOW** — generic, tiny README |
| `github-final-project` | Shell | (empty desc) | 297B | 2025-12-15 | **LOW** — boilerplate exercise |
| `agile-final-project` | — | Agile/Scrum final project | No README | 2025-11-22 | **LOW** — no code, planning only |
| `skills-introduction-to-github` | — | "My clone repository" | 3KB | 2026-11-07 | **NONE** — tutorial artifact |

### Public — Forks (8)

| Repo | Parent (apparent) | Branches | Assessment |
|------|-------------------|----------|------------|
| `foundryvtt-docker-upstream` | felddy/foundryvtt-docker | 8 | **KEEP** — upstream tracking for `foundryvtt-docker` |
| `fgxgm-SecurityCheckSample` | unknown | 12 | **INVESTIGATE** — 12 branches suggests real coursework |
| `tuoni-mcp-1` | shell-dot/tuoni-mcp | 2 | **REMOVE** — superseded by `[private: tuoni-mcp-fork]` |
| `graphy_server` | unknown | 4 | **REMOVE** — desc "tax-calculator", unrelated noise |
| `wtecc-CICD_PracticeCode` | unknown | 2 | **REMOVE** — practice code, `ci-cd-final-project` exists |
| `mcino-Introduction-to-Git-and-GitHub` | unknown | 3 | **REMOVE** — intro tutorial |
| `NLP-Emotion-Detection` | unknown | 1 | **KEEP/ARCHIVE** — shows NLP/ML skills if contributions exist |
| `robot-shop` | instana/robot-shop | 1 | **REMOVE** — pure fork, no additions |

### Private (20)

| Repo | Language | Description | Last Push | Notes |
|------|----------|-------------|-----------|-------|
| `[private: tuoni-mcp-fork]` | Shell | — | 2026-11-21 | Active, security tooling |
| `[private: C2-plugins]` | Python | Custom Tuoni C2 plugins | 2026-11-21 | Active, security tooling |
| `homelab` | HCL | "My repo for homelab work" | 2026-11-20 | **ARCHIVED** — superseded by `homelab_infra` |
| `[private: homelab-planning]` | HTML | — | 2026-11-08 | Active planning |
| `obsidian` | Shell | Obsidian vault | 2026-05-25 | Personal knowledge base |
| `dnd` | — | — | 2026-05-26 | Personal/hobby |
| `my_cv_pub` | — | Public CV sharing | 2026-03-16 | Employment asset |
| `my_cv` | — | CV workspace | 2026-03-16 | Employment asset |
| `comptia_net_plus` | Shell | CompTIA Net+ notes | 2026-04-15 | Cert study |
| `nosense_ip_updater` | Python | Dev tools | 2026-02-01 | Utility |
| `[private: offensive-ansible]` | Python | "[RANGE-ENV]" | 2026-01-25 | Security tooling |
| `my_ai_package` | Python | AI package base | 2026-01-16 | Experimental |
| `continue-agent-config` | — | Continue.dev agent config | 2026-06-14 | Utility |
| `Ai_Suite` | Python | Self-hosted AI (Podman) | 2025-08-27 | Experimental |
| `supabase-project` | PLpgSQL | — | 2025-08-21 | Experimental |
| `local_ai_pack` | Python | — | 2025-07-31 | Experimental, likely superseded by `my_ai_package` |
| `VMHBPi` | HTML | Web kiosk app | 2025-06-06 | Niche utility |
| `event` | Python | — | 2025-03-18 | Unknown purpose |
| `DnDCharacterCreator` | — | — | 2025-03-11 | Hobby/personal |
| `PCEP_Notes` | Python | PCEP cert notes | 2025-01-25 | Cert study |
| `haikus-for-codespaces` | EJS | — | 2025-01-25 | Tutorial artifact |

---

## Tier 1 — Quick Wins (description + topics + README fixes)

Repos with high portfolio value but missing metadata. Fix in one PR-less batch of `gh repo edit` commands.

### Descriptions to add/fix

| Repo | Current | Proposed |
|------|---------|----------|
| `azure-dev-harness` | (empty) | "Azure DevOps development harness — containerized dev environment with CI/CD pipelines" |
| `devops-capstone-project` | (empty) | "IBM DevOps Capstone — Kubernetes microservices with CI/CD, monitoring, and GitOps" |
| `my_claude_dev` | "My Claude Dev Template" | "AI-powered development framework — Claude Code orchestration with MCP servers, safety gates, and multi-mode operation" |
| `homelab_infra` | "An automated homelab deployment for software development" | Fine as-is, maybe shorten to "Automated homelab infrastructure — Docker, Terraform, Ansible" |
| `todo_project` | (empty) | "Python task management API — REST endpoints with Flask" (verify actual content first) |
| `github-final-project` | (empty) | Add description or archive |
| `project_dungeon` | "This is a project to upskil..." | "AI-assisted development upskilling — agentic coding workflows and pair-programming patterns" |

### Topics to add (zero topics on every repo currently)

| Repo | Suggested Topics |
|------|-----------------|
| `my_claude_dev` | `claude-code`, `mcp`, `ai-automation`, `devops`, `security` |
| `claude_template_repo` | `claude-code`, `template`, `ai-development` |
| `azure-dev-harness` | `azure`, `devops`, `dev-container`, `ci-cd` |
| `homelab_infra` | `homelab`, `infrastructure-as-code`, `docker`, `automation` |
| `medicat-usb` | `usb-tools`, `rescue-disk`, `ventoy`, `linux` |
| `foundryvtt-docker` | `foundryvtt`, `docker`, `self-hosted`, `gaming` |
| `foundry-gm-claude-plugin` | `foundryvtt`, `claude-code`, `plugin`, `ai` |
| `devops-capstone-project` | `devops`, `kubernetes`, `ci-cd`, `python` |
| `ci-cd-final-project` | `ci-cd`, `python`, `testing`, `automation` |
| `tdd-bdd-final-project` | `tdd`, `bdd`, `python`, `testing` |

### README improvements needed

| Repo | Issue | Fix |
|------|-------|-----|
| `todo_project` | 98 bytes — essentially empty | Add proper README or archive |
| `github-final-project` | 297 bytes — minimal | Add proper README or archive |
| `agile-final-project` | No README at all | Add README or archive |
| `ci-cd-final-project` | 1KB — likely minimal | Expand with what was learned, tech used |
| `tdd-bdd-final-project` | 2KB — likely course default | Expand with what was learned |

---

## Tier 2 — Archive Candidates

Repos with no ongoing use and no unique portfolio value. Archive = still visible, marked as read-only, clearly "past work."

| Repo | Reason | Action |
|------|--------|--------|
| `skills-introduction-to-github` | Tutorial artifact, "My clone repository" | Archive |
| `agile-final-project` | No code, no README, planning-only exercise | Archive |
| `todo_project` | Generic, empty README, no distinguishing value | Archive (unless README upgrade makes it worthwhile) |
| `github-final-project` | Empty description, tiny README, boilerplate | Archive |
| `haikus-for-codespaces` (private) | Tutorial artifact | Archive |

---

## Tier 3 — Coursework Repos

These demonstrate learning trajectory. Employer value depends on presentation.

### Worth keeping and polishing

| Repo | Shows | Improvement |
|------|-------|-------------|
| `devops-capstone-project` | DevOps pipeline, K8s, CI/CD | Add description, expand README with architecture diagram, tech stack summary |
| `ci-cd-final-project` | CI/CD pipelines | Add description, improve README to explain pipeline stages |
| `tdd-bdd-final-project` | Testing methodology | Improve README to explain testing approach and what was learned |
| `M5_Projects` | Python breadth | **Consider splitting** best projects into standalone repos, or at minimum add a table of contents README |
| `fgxgm-SecurityCheckSample` | Security skills (12 branches!) | Investigate — if substantial, improve description |
| `NLP-Emotion-Detection` | ML/NLP skills | If contributions exist beyond fork, improve and feature |

### Consolidation opportunity

`M5_Projects` is a catch-all with 47KB README and 30+ commits. If it contains distinct projects:
- Extract 1-2 best projects as standalone repos
- Archive `M5_Projects` or keep as reference
- Standalone repos with focused READMEs show better than a monolith

---

## Tier 4 — Fork Cleanup

| Fork | Action | Reason |
|------|--------|--------|
| `tuoni-mcp-1` | **Delete** | Superseded by `[private: tuoni-mcp-fork]`. Noise. |
| `graphy_server` | **Delete** | "tax-calculator" — irrelevant, no meaningful work |
| `wtecc-CICD_PracticeCode` | **Delete** | Practice exercises, `ci-cd-final-project` covers this |
| `mcino-Introduction-to-Git-and-GitHub` | **Delete** | Intro tutorial, adds noise |
| `robot-shop` | **Delete** | Pure fork, no additions, 1 branch |
| `foundryvtt-docker-upstream` | **Keep** | Upstream tracking for active project |
| `fgxgm-SecurityCheckSample` | **Investigate** | 12 branches suggests real coursework — check before deciding |
| `NLP-Emotion-Detection` | **Keep if contributions** | ML skills are valuable — check for original work |

**Impact:** Removing 5 forks cuts noise significantly. Public repo count drops from 24 to 19.

---

## Tier 5 — Profile Optimization

### Profile README (does not exist — create it)

Create `Moon-Knight13/Moon-Knight13` repo with `README.md`. Content:

```markdown
# Hi, I'm Chris

DevOps engineer and security practitioner. I build automation frameworks,
AI-powered development tools, and infrastructure-as-code.

## What I'm working on
- **[my_claude_dev]** — AI-powered dev framework with Claude Code orchestration
- **[homelab_infra]** — Automated homelab with Docker, Terraform, Ansible
- **[azure-dev-harness]** — Azure DevOps containerized development environment

## Skills
`Python` `Shell/Bash` `Docker` `Kubernetes` `Terraform` `Ansible`
`Azure DevOps` `CI/CD` `Claude Code/MCP` `Security Testing`

## Certifications & Learning
CompTIA Net+ (study), PCEP, IBM DevOps Professional Certificate courses
```

### Pin strategy (6 slots)

Currently pinned: only `claude_template_repo`.

**Recommended pins (priority order):**

1. `my_claude_dev` — flagship project, most sophisticated
2. `homelab_infra` — IaC skills, employer-relevant
3. `azure-dev-harness` — cloud DevOps
4. `claude_template_repo` — reusable tool, has a star
5. `medicat-usb` — practical utility, shows initiative
6. `devops-capstone-project` — formal coursework showing pipeline skills

### Bio update

Current: "My personal GitHub for coding projects, AI, Automation, Cyber Security and Ethical hacking."

**Proposed:** "DevOps engineer | AI automation | Infrastructure-as-Code | Security practitioner"

Shorter, professional, keyword-rich.

### Repos that actively hurt the portfolio

| Repo | Problem |
|------|---------|
| `skills-introduction-to-github` | "My clone repository" — screams tutorial noise |
| `tuoni-mcp-1` | "Good vibes only..." — unprofessional description on a fork |
| `graphy_server` | "tax-calculator" — confusing, unrelated |
| `todo_project` | 98-byte README, empty description — looks abandoned |
| `github-final-project` | Empty description, minimal README |

All five should be archived or deleted to clean public-facing profile.

---

## Execution Order

1. **Fork cleanup** — delete 5 junk forks (immediate noise reduction)
2. **Archive** — archive 5 dead repos
3. **Descriptions + topics** — `gh repo edit` batch on all kept public repos
4. **Profile README** — create `Moon-Knight13/Moon-Knight13` repo
5. **Pin repos** — set 6 pins
6. **Bio update** — `gh api` to update profile
7. **README improvements** — coursework repos get expanded READMEs
8. **M5_Projects investigation** — check if worth splitting

### Commands for Step 1 (fork cleanup)

```bash
gh repo delete Moon-Knight13/tuoni-mcp-1 --yes
gh repo delete Moon-Knight13/graphy_server --yes
gh repo delete Moon-Knight13/wtecc-CICD_PracticeCode --yes
gh repo delete Moon-Knight13/mcino-Introduction-to-Git-and-GitHub --yes
gh repo delete Moon-Knight13/robot-shop --yes
```

### Commands for Step 2 (archive)

```bash
gh repo archive Moon-Knight13/skills-introduction-to-github --yes
gh repo archive Moon-Knight13/agile-final-project --yes
gh repo archive Moon-Knight13/todo_project --yes
gh repo archive Moon-Knight13/github-final-project --yes
```

### Commands for Step 3 (descriptions — sample)

```bash
gh repo edit Moon-Knight13/azure-dev-harness --description "Azure DevOps development harness — containerized dev environment with CI/CD pipelines"
gh repo edit Moon-Knight13/my_claude_dev --description "AI-powered development framework — Claude Code orchestration with MCP servers, safety gates, and multi-mode operation"
# ... repeat for each
```

---

## Private Repo Notes

Not public-facing, but worth noting:

- `homelab` — already archived, correct
- `local_ai_pack` and `Ai_Suite` — likely superseded by `my_ai_package`. Consider archiving both.
- `event` — unknown purpose, 2025 vintage. Investigate or archive.
- `haikus-for-codespaces` — tutorial artifact, archive
- `DnDCharacterCreator` and `dnd` — hobby repos, fine as private

---

## Summary Metrics

| Metric | Before | After (projected) |
|--------|--------|-------------------|
| Public repos | 24 | 14-16 |
| Repos with descriptions | ~60% | 100% |
| Repos with topics | 0% | 100% (public) |
| Pinned repos | 1 | 6 |
| Profile README | No | Yes |
| Fork noise | 8 forks | 2-3 forks |
| Archived (public) | 0 | 4-5 |
