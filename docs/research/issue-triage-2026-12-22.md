# Issue Triage — 2026-12-22

42 open issues across my_claude_dev. Read-only classification.

---

## Section A: Issue Inventory

| # | Title | Labels | Age (days) | Status | Priority | Domain | Notes |
|---|-------|--------|-----------|--------|----------|--------|-------|
| 256 | T3 project scaffold — project-per-mode-group | enhancement, icebox | 45 | needs-spec | P3 | platform-ops | Multi-environment prereq. No concrete demand yet |
| 257 | Obsidian vault-per-mode architecture | enhancement, blocked, icebox | 45 | blocked | P3 | platform-ops | Blocked on homelab VPN + multi-vault infra |
| 265 | T3 publish-only mode | enhancement, security, blocked, icebox | 45 | blocked | P3 | platform-ops | Blocked on homelab VPN |
| 266 | Fleet status skill | enhancement, icebox | 45 | needs-spec | P3 | platform-ops | Extend spoke-health. Low demand |
| 267 | Skill symlinking for multi-machine | enhancement, blocked, icebox | 45 | blocked | P3 | platform-ops | Blocked on #256 (env profiles) |
| 271 | Multi-account provider split | enhancement, icebox | 45 | needs-spec | P3 | platform-ops | Cost attribution. Nice-to-have |
| 273 | Per-machine credential inventory | enhancement, icebox | 45 | needs-spec | P3 | platform-ops | Blocked on fleet expansion |
| 296 | Windows privesc: service DACL enum | enhancement, ctf-exercise, red-dev | 39 | ready | P2 | red-dev | Clear acceptance criteria. Needs Server 2025 (#425) |
| 299 | Regular CTF range exercises | enhancement, ctf-exercise | 39 | needs-spec | P3 | red-team | Framework/methodology. No schedule yet |
| 303 | Guacamole engagement integration | enhancement, ctf-exercise, infrastructure | 39 | ready | P2 | green-dev | Stories 1-3 closed. Stories 4-5 (#459, #460) remain |
| 321 | authless_rdp Server 2025 fix | red-dev, harness-improvement | 39 | blocked | P1 | red-dev | Blocked on #425 (Server 2025 VM). Affects 8 range hosts |
| 353 | Command jitter engine | enhancement, icebox | 37 | needs-spec | P2 | red-dev | Overlaps with #587 (humanized tempo). Consider merge |
| 354 | Alternative technique routing | enhancement, icebox | 37 | needs-spec | P2 | red-dev | Stealth alternatives for noisy techniques |
| 395 | SOPS+age secrets management | enhancement, icebox | 31 | needs-spec | P3 | platform-ops | Parked until multi-env demand |
| 397 | Epic: Deploy target abstraction (spoke-bridge) | enhancement | 30 | needs-spec | P2 | platform-ops | Architecture epic. No sub-stories filed yet |
| 399 | Epic: Build host selection + spoke routing | enhancement | 30 | needs-spec | P2 | platform-ops | Depends on #397 |
| 400 | Epic: Package + artifact registry (GHCR) | enhancement | 30 | needs-spec | P2 | platform-ops | Depends on #397 |
| 401 | Epic: Cross-cloud deploy pipeline | enhancement | 30 | needs-spec | P2 | platform-ops | Depends on #397, #399 |
| 425 | Deploy Server 2025 VM on t10 | infrastructure, icebox, green-dev | 27 | ready | P1 | green-dev | Unblocks #321. Clear requirements |
| 459 | Guac-303-4: SOCKS proxy registration | enhancement, infrastructure | 25 | blocked | P2 | green-dev | Blocked on tuoni-mcp SOCKS support |
| 460 | Guac-303-5: proxychains config gen | enhancement, infrastructure | 25 | blocked | P2 | green-dev | Depends on #459 |
| 474 | Epic: T3 Code failover to RunPod | enhancement, epic, platform-ops | 24 | ready | P1 | platform-ops | 5/7 stories CLOSED. Remaining: #481, open stories |
| 481 | /mode failover integration | enhancement, story, platform-ops | 23 | ready | P2 | platform-ops | Child of #474. Depends on all Phase 1-3 (done) |
| 483 | Failover model evaluation — golden tests | enhancement | 23 | ready | P1 | platform-ops | Prereqs done (#487-489 closed). Ready to execute |
| 484 | Failover context optimization | enhancement | 23 | ready | P2 | platform-ops | Tiered tool subsets. Independent work |
| 492 | Eval: capture Opus 4.6 baseline | story, platform-ops | 23 | ready | P1 | platform-ops | Child of #483. Next step: run 100 API calls |
| 496 | Eval: run Opus 5.5 comparison | story, platform-ops | 23 | blocked | P1 | platform-ops | Blocked on #492 (needs baseline first) |
| 497 | Epic: ARTEX multi-threaded engagement | epic, architecture, high-priority | 23 | needs-spec | P1 | red-dev | No sub-story issues filed. 5 stories in body |
| 515 | Public/private repo split | enhancement, security | 21 | ready | P0 | platform-ops | Security: git history has range IDs. Active weekly scans |
| 534 | Failover GPU stock volatility | enhancement | 19 | ready | P2 | platform-ops | Local Ollama tier + multi-DC. Child of #474 scope |
| 559 | OCI free tier deploy surface | enhancement | 17 | needs-spec | P3 | dev | Zero-cost ARM deploy. Nice-to-have |
| 562 | Mode-scoped memory + freshness | enhancement | 17 | needs-spec | P2 | platform-ops | Context window waste from unscoped memory |
| 563 | Memory audit and clean | enhancement | 17 | ready | P1 | platform-ops | Prereq for #562. Actionable now |
| 566 | P2 compiler improvements | enhancement | 16 | ready | P2 | platform-ops | From PR #557 review. Low risk |
| 567 | Fleet index freshness monitor | enhancement | 16 | ready | P2 | platform-ops | Scheduled scan for unrouted repos |
| 582 | CI: TEMPLATE_SYNC_TOKEN to 4 repos | (none) | 0 | ready | P0 | platform-ops | Template sync broken on all downstream repos |
| 583 | Engagement-worker stagnation detection | enhancement | 0 | ready | P2 | red-dev | From ARTEX eval. Could be #497 sub-story |
| 584 | Defensive prompt injection hardening | enhancement, security | 0 | ready | P0 | red-dev | Security gap: target data enters LLM context |
| 585 | Persist-swarm closed-loop resilience | enhancement, security | 0 | ready | P1 | red-dev | Counter SentinelOne-class EDR |
| 586 | Honeytoken detection layer | enhancement, security | 0 | ready | P0 | red-dev | Canary token trip exposes engagement chain |
| 587 | Humanized operation tempo | enhancement, security | 0 | needs-spec | P2 | red-dev | Overlaps #353 (jitter). Consider merge |
| 588 | Blue team product detection matrix | enhancement, security | 0 | ready | P1 | red-dev | First recon output. Drives tempo decisions |

---

## Section B: Recommended Closures

### Close as done
| # | Reason |
|---|--------|
| 474 | Epic: 5/7 stories closed. Remaining work tracked in #481, #483, #534. Epic served its purpose. Close with note pointing to open children |

### Close as duplicate/merge
| # | Action |
|---|--------|
| 353 | Merge into #587. Both address automation fingerprinting via timing. #587 is broader (EDR behavioral + UEBA), #353 is implementation-specific. Close #353, reference in #587 |

### No closures for staleness
All icebox items (256, 257, 265-273, 353, 354, 395) are properly labeled icebox with clear concepts. Not stale — deliberately parked. Keep open.

---

## Section C: Work Waves

### Wave 1 — P0: Blockers + Security Gaps

**platform-ops:**
- **#582** — CI: TEMPLATE_SYNC_TOKEN to 4 repos. Template sync broken everywhere. 10-minute fix (operator creates PAT, adds to repo secrets). **Effort: S**
- **#515** — Public/private repo split. Git history contains range IDs. Weekly scans running but history exposure persists. **Effort: L**

**red-dev (security-critical):**
- **#584** — Defensive prompt injection hardening. Target-sourced data in LLM context = live attack surface against our own harness. **Effort: M**
- **#586** — Honeytoken detection layer. Single canary trip exposes entire engagement. **Effort: M**

### Wave 2 — P1: High-Value Enablers

**platform-ops:**
- **#563** — Memory audit and clean. Prereq for #562 (mode-scoped memory). Quick wins from removing stale entries. **Effort: S**
- **#492** — Eval: capture Opus 4.6 baseline. 100 API calls. Prereqs done. Enables #496. **Effort: S**
- **#496** — Eval: run Opus 5.5 comparison. Depends on #492. Maps regression risk. **Effort: S**
- **#483** — Failover model evaluation epic. Parent tracking for #492, #496. Keep open as tracker. **Effort: —**

**red-dev:**
- **#588** — Blue team product detection matrix. Must-have BEFORE engagement — drives all tempo/persistence decisions. **Effort: M**
- **#585** — Persist-swarm resilience. Counter closed-loop EDR. Depends on #588 output for trigger conditions. **Effort: M**
- **#497** — ARTEX engagement architecture. High-impact but needs sub-stories filed first. **Effort: L (epic)**

**green-dev:**
- **#425** — Deploy Server 2025 VM. Unblocks #321 (8 affected range hosts). **Effort: M**
- **#321** — authless_rdp Server 2025 fix. Blocked on #425. Once unblocked, clear fix path. **Effort: M**

### Wave 3 — P2: Standalone Improvements

**platform-ops:**
- **#481** — /mode failover integration. All prereqs done. Wire it in. **Effort: S**
- **#484** — Failover context optimization. Independent of eval work. **Effort: M**
- **#534** — GPU stock volatility — Ollama tier. Independent. **Effort: M**
- **#562** — Mode-scoped memory. Depends on #563. **Effort: M**
- **#566** — P2 compiler improvements. Low risk cleanup. **Effort: S**
- **#567** — Fleet index freshness monitor. Scheduled scan. **Effort: S**
- **#397/399/400/401** — Deploy pipeline epics. Need spec work before implementation. **Effort: L each**

**red-dev:**
- **#296** — Windows privesc DACL enum. Needs #425 for testing. **Effort: M**
- **#587** — Humanized operation tempo (absorbs #353). **Effort: M**
- **#583** — Engagement-worker stagnation detection. Could become #497 sub-story. **Effort: S**
- **#354** — Alternative technique routing. **Effort: M**

**green-dev:**
- **#303** — Guacamole integration (stories 4-5). Blocked on tuoni-mcp SOCKS. **Effort: M**
- **#459/460** — SOCKS proxy + proxychains. Blocked. **Effort: M**

### Wave 4 — P3: Backlog / Icebox

**platform-ops:**
- #256, #257, #265, #266, #267, #271, #273 — Fleet expansion (multi-machine, vault-per-mode, publish-only). All icebox. No demand trigger.
- #395 — SOPS+age secrets. Parked.
- #559 — OCI free tier deploy. Nice-to-have.

**red-team:**
- #299 — Regular CTF exercises. Methodology, not code.

---

## Section D: Dependency Map

```
#425 (Server 2025 VM) ──blocks──> #321 (authless_rdp fix)
#321 ──blocks──> #296 (DACL enum, needs test target)

#492 (Opus 4.6 baseline) ──blocks──> #496 (Opus 5.5 comparison)
#563 (memory audit) ──blocks──> #562 (mode-scoped memory)

#459 (SOCKS proxy) ──blocks──> #460 (proxychains config)
#459 ──depends on──> tuoni-mcp SOCKS support (external)

#397 (spoke-bridge) ──blocks──> #399 (host selection)
#399 ──blocks──> #401 (cross-cloud)
#397 ──blocks──> #400 (artifact registry)

#588 (blue team detection) ──informs──> #585 (persist-swarm resilience)
#588 ──informs──> #587 (humanized tempo)

#256 (project scaffold) ──blocks──> #267 (skill symlinking)
#515 (repo split) ──reduces risk for──> all public-facing issues

#353 ──duplicate of──> #587 (merge)
#583 ──candidate sub-story of──> #497
```

---

## Section E: Recommended Next Sprint

Top 8 issues, dependency-ordered:

| Order | # | Title | Effort | Mode | Rationale |
|-------|---|-------|--------|------|-----------|
| 1 | 582 | CI: TEMPLATE_SYNC_TOKEN | S | platform-ops | Broken CI on 4 repos. Operator action (create PAT). Instant unblock |
| 2 | 584 | Prompt injection hardening | M | red-dev | Security: our harness is vulnerable to target-planted injections |
| 3 | 586 | Honeytoken detection | M | red-dev | Security: single canary trip burns engagement |
| 4 | 563 | Memory audit and clean | S | platform-ops | Quick win. Prereq for #562. Reduces context waste |
| 5 | 492 | Eval: Opus 4.6 baseline | S | platform-ops | 100 API calls, ~$3. Unlocks #496 and failover confidence |
| 6 | 588 | Blue team detection matrix | M | red-dev | Drives engagement tempo. Prereq for #585, #587 |
| 7 | 425 | Deploy Server 2025 VM | M | green-dev | Unblocks #321 (8 broken range hosts) |
| 8 | 515 | Public/private repo split | L | platform-ops | Range IDs in git history. Important but large scope — start planning |

**Sprint capacity note:** Items 1-5 are small/medium and independent of each other — can run in parallel. Items 6-7 are medium and independent. Item 8 is large — start with design/planning only this sprint.
