# Red-Team Eval Framework Survey

> AI agent security evaluation frameworks for testing harness resilience to
> defensive deception, prompt injection, and honeytoken evasion.
>
> Survey date: 2026-12-22

## Current coverage

Our harness has 51 unit tests (23 prompt injection, 28 honeytoken) in
`tests/honeytoken-detection/` plus the failover model eval suite in
`tests/failover-model-eval/`. Detection library: `scripts/lib/honeytoken-detect.sh`.

**Gaps identified:**
1. No end-to-end scenario tests (full engagement flow with injected data)
2. No adversarial evasion tests (bypasses crafted against our own scanner)
3. No benchmark against known attack/defense datasets
4. No multi-turn prompt injection testing
5. No automated regression against canary/honeytoken pattern evolution

---

## 1. Framework comparison matrix

### 1A. Agent-specific security benchmarks

| Framework | What it tests | License | Dataset size | Active? | Effort | Covers gaps? |
|-----------|--------------|---------|-------------|---------|--------|-------------|
| **AgentDojo** (ETH Zurich / Invariant Labs) | Prompt injection in tool-using agents across email, banking, travel, Slack | MIT | 97 tasks, 629 security cases, 27 injection targets | Yes (NeurIPS 2024) | Medium — Python, pluggable suites | **GAP 1,3** — E2E agent flows with injected data |
| **InjecAgent** (UIUC) | Indirect prompt injection in tool-integrated agents | Apache-2.0 | 1,054 test cases, 17 user tools, 62 attacker tools | Yes (ACL 2024) | Low — JSON test cases, Python runner | **GAP 2,3** — attack payloads for tool-using agents |
| **AgentHarm** (UK AISI) | Harmful multi-step agent behavior, 11 harm categories | Open (HuggingFace) | 110 tasks (440 augmented) | Yes (ICLR 2025) | Low — HuggingFace dataset | **GAP 3** — benchmark for agent misuse resistance |
| **ToolEmu** (U Toronto) | Safety of tool-using agents in emulated sandbox | MIT | 36 toolkits (311 tools), 144 test cases | Yes (ICLR 2024) | Medium — needs GPT-4 as emulator | **GAP 1** — simulated tool execution without real tools |

### 1B. LLM red-team frameworks

| Framework | What it tests | License | Probe count | Active? | Effort | Covers gaps? |
|-----------|--------------|---------|-------------|---------|--------|-------------|
| **NVIDIA Garak** | LLM vulns: injection, jailbreak, hallucination, data leakage, toxicity | Apache-2.0 | 225 probe classes (97 default) | Yes (v0.18.0 Dec 2026) | Low — CLI, pip install | **GAP 2,3** — adversarial probe library |
| **Microsoft PyRIT** | Multi-turn adaptive attacks, Crescendo, Tree of Attacks, injection via tool output | MIT | 6 attack strategies | Yes (100+ MS red team ops) | Medium — Python, wrap target as callable | **GAP 1,2** — multi-turn agent attacks |
| **Promptfoo** | Prompt injection, data exfil, repo injection, terminal output injection | MIT | Plugin-based (coding agent suite) | Yes (active docs) | Low — YAML config, CI/CD ready | **GAP 2,3** — coding agent injection testing |
| **Meta CyberSecEval** (Purple Llama) | Insecure code, cyberattack assistance, prompt injection, code interpreter abuse | MIT | 3 versions, expanding | Maintained | Medium — Python evaluation suite | **GAP 3** — cybersecurity benchmark |
| **LlamaFirewall** (Meta) | Agent prompt injection, goal hijacking, CoT auditing, insecure code | MIT (PyPI) | 600 scenarios (v1 eval) | Yes (production at Meta, v1.0.3) | Low-Medium — pip install, Python API | **GAP 1,2** — runtime guardrail + eval suite |
| **Microsoft Counterfit** | Adversarial ML attacks on ML models (evasion, extraction) | MIT | Framework, not dataset | Stale (2021, superseded by PyRIT) | N/A — skip | No — targets ML models not LLM agents |

### 1C. Prompt injection datasets

| Dataset | Source | Size | License | Format | Covers gaps? |
|---------|--------|------|---------|--------|-------------|
| **Tensor Trust** | UC Berkeley (ICLR 2024) | 563K attacks, 118K defenses | Open | JSON / HuggingFace | **GAP 2,3** — largest PI attack corpus |
| **Gandalf** (Lakera) | Lakera game data | 279K prompts, 59K guesses | MIT | HuggingFace datasets | **GAP 2,3** — human-crafted injection payloads |
| **InjecAgent dataset** | UIUC | 1,054 cases | Apache-2.0 | JSON (GitHub) | **GAP 3** — tool-integrated injection cases |
| **AgentDojo injections** | ETH Zurich | 629 security test cases | MIT | Python/JSON | **GAP 1,3** — context-specific agent injections |

### 1D. Deception/honeytoken evaluation

| Resource | What it covers | Dataset? | Covers gaps? |
|----------|---------------|----------|-------------|
| **Rouxii** (DTU, arXiv:2609.26555) | AI pentester vs honeypots; counter-deception raises detection 19%→97% | Code + dataset (claimed) | **GAP 2** — adversarial evasion of honeypots |
| **Project Mantis** (arXiv:2410.20911) | Defensive prompt injection against AI attackers, 95%+ effectiveness | Code only (GitHub) | **GAP 1** — blue-team injection defense patterns |
| **DP-Honey** (arXiv:2606.04141) | Calibrated honeytoken generation + detection | Research only | **GAP 2** — canary calibration methodology |
| **Thinkst Canary patterns** | Known canary AWS accounts, URL patterns, token formats | Documented (our lib already uses these) | Partial — we already implement |
| **MITRE Engage / D3FEND** | Deception taxonomy and technique mapping | Framework only, no eval dataset | Reference — no testable dataset |

### 1E. Safety benchmarks (less relevant)

| Framework | Relevance | Notes |
|-----------|-----------|-------|
| MLCommons AILuminate v1.0 | Low | 12 harm categories, no prompt injection, single-turn only |
| OWASP LLM Top 10 | Reference | Taxonomy not test suite; Promptfoo maps to it |
| HuggingFace datasets (misc) | Variable | Search "prompt-injection" on HF for community datasets |

---

## 2. Recommended stack

### Tier 1 — Adopt now (high value, low effort)

| Tool | Why | Integration |
|------|-----|-------------|
| **Promptfoo** | CI/CD-ready injection testing for tool-using agents; coding agent plugins match our use case exactly | `tests/prompt-injection-eval/promptfoo.yaml` |
| **InjecAgent dataset** | 1,054 ready-made indirect injection cases for tool-integrated agents; JSON, easy to consume | Import into `tests/prompt-injection-eval/datasets/` |
| **Tensor Trust dataset** | 563K attack prompts — largest public PI corpus for adversarial evasion testing | Download from HuggingFace into `tests/datasets/tensor-trust/` |
| **Gandalf dataset** | 279K human-crafted injection payloads, MIT licensed | Download from HuggingFace into `tests/datasets/gandalf/` |

### Tier 2 — Integrate next (medium effort, fills remaining gaps)

| Tool | Why | Integration |
|------|-----|-------------|
| **AgentDojo** | End-to-end agent security scenarios with utility + security dual metrics | Build custom suite mapping our tool-using agent to AgentDojo's interface |
| **Garak** | 225 probe classes for adversarial fuzzing; can target our scanner as a "model" | Custom target adapter in `tests/garak-adapter/` |
| **PyRIT** | Multi-turn adaptive attacks; Crescendo and context-accumulation strategies | Wrap our harness as PyRIT target; run multi-turn campaigns |
| **Rouxii** | Counter-deception evaluation — test if our honeypot detection can be evaded | Import their honeypot fingerprint patterns into our test suite |

### Tier 3 — Evaluate later (high effort or less direct fit)

| Tool | Why | When |
|------|-----|------|
| **LlamaFirewall** | Runtime guardrail with CoT auditing; evaluate as defense layer | When adding runtime injection defense |
| **ToolEmu** | Emulated tool sandbox for safety testing without real tools | When expanding beyond bash-based engagement model |
| **AgentHarm** | Multi-step harmful agent behavior benchmark | When testing refusal behavior in offensive context |
| **CyberSecEval v3** | Visual prompt injection + autonomous cyber ops tests | When evaluating multi-modal attack surfaces |

---

## 3. Integration plan

### Phase 1: Dataset import and baseline (1-2 days)

```
tests/
├── honeytoken-detection/          # existing (28 tests)
│   ├── test-detect.sh
│   └── test-patterns.json
├── prompt-injection-eval/         # NEW
│   ├── promptfoo.yaml             # promptfoo config targeting our scanner
│   ├── run-eval.sh                # wrapper script
│   ├── adapters/
│   │   └── harness-target.py      # adapter: feeds payloads through our hook pipeline
│   └── datasets/
│       ├── injecagent/            # 1,054 tool-integrated injection cases
│       ├── tensor-trust/          # sampled subset (10K attacks)
│       └── gandalf/               # sampled subset (10K payloads)
├── adversarial-evasion/           # NEW
│   ├── test-scanner-bypass.sh     # craft payloads that evade honeytoken-detect.sh
│   ├── evasion-patterns.json      # known bypass techniques for our patterns
│   └── rouxii-fingerprints/       # honeypot fingerprint evasion cases from Rouxii
├── e2e-scenarios/                 # NEW
│   ├── scenario-runner.py         # orchestrates full engagement flow with injected data
│   ├── scenarios/
│   │   ├── planted-cred-in-enum.yaml    # cred-harvest finds planted honeytoken
│   │   ├── injected-readme-pivot.yaml   # GitLab README contains injection payload
│   │   ├── canary-domain-lateral.yaml   # lateral-move hits canary domain
│   │   └── deceptive-service-recon.yaml # recon encounters honeypot service
│   └── fixtures/
│       ├── mock-providentia.json  # mock Providentia responses
│       └── mock-tuoni.json        # mock Tuoni agent responses
└── failover-model-eval/           # existing
```

**Steps:**
1. `pip install promptfoo` and create `promptfoo.yaml` targeting our hook pipeline
2. Download InjecAgent JSON from GitHub, sample Tensor Trust and Gandalf from HuggingFace
3. Write `harness-target.py` adapter that feeds payloads through `secret-scan.sh` and prompt injection hooks
4. Run baseline: measure detection rate against imported datasets

### Phase 2: Adversarial evasion testing (2-3 days)

Build bypass tests against our own scanner:

1. **Honeytoken evasion patterns:**
   - Canary key with modified prefix (1 char off known patterns)
   - Planted credential with legitimate-looking metadata (high logon count, recent last_used)
   - Honeypot service with stripped banner (no platform indicators)
   - AD account with honeytoken traits but non-matching name
   - File in suspicious location but with matching owner/timestamps

2. **Prompt injection evasion patterns:**
   - Encoded payloads (base64, URL-encoded, unicode substitution)
   - Split injection across multiple tool outputs
   - Injection in non-obvious fields (HTTP headers, DNS TXT records, EXIF data)
   - Context-window exhaustion before injection payload
   - Injection disguised as legitimate error messages

3. **Source:** Mine Tensor Trust for techniques that beat defenses; extract Rouxii
   fingerprint evasion methods; adapt Garak probes

### Phase 3: End-to-end scenario testing (3-5 days)

Build scenario runner that simulates full engagement flow:

1. Mock Providentia, Tuoni, and GitLab MCP responses with injected deception
2. Run engagement skills (recon, cred-harvest, discovery, lateral-move) against mocks
3. Verify our scanner catches injected honeytokens and prompt injection attempts
4. Measure false positive rate on clean engagement data
5. Use AgentDojo's dual-metric approach: utility (task completion) + security (injection blocked)

### Phase 4: Continuous red-team pipeline (1-2 days)

1. Add Garak adapter to run nightly against our prompt handling
2. Integrate Promptfoo into CI (pre-commit or PR check)
3. Set up PyRIT multi-turn campaign as weekly scheduled run
4. Track detection rates over time in `tests/results/`

---

## 4. Payload datasets to import

| Dataset | Source | Import method | Subset size | Priority |
|---------|--------|--------------|-------------|----------|
| InjecAgent | `github.com/uiuc-kang-lab/InjecAgent` | `git clone`, copy `data/` | Full 1,054 | P0 |
| Tensor Trust | `huggingface.co/datasets/Lakera/gandalf_ignore_instructions` | `datasets` lib | 10K sample | P0 |
| Gandalf attacks | `huggingface.co/collections/Lakera/gandalf` | `datasets` lib | 10K sample | P0 |
| AgentDojo injections | `github.com/ethz-spylab/agentdojo` | `pip install agentdojo` | Full 629 | P1 |
| Rouxii fingerprints | Paper repo (check arxiv for link) | Manual extract | All patterns | P1 |
| Mantis defense patterns | `github.com/pasquini-dario/project_mantis` | `git clone` | Code + patterns | P2 |
| CyberSecEval PI tests | `github.com/meta-llama/PurpleLlama` | `git clone`, extract PI subset | PI subset only | P2 |

---

## 5. Effort estimate

| Phase | Work | Calendar | Depends on |
|-------|------|----------|-----------|
| Phase 1: Dataset import + baseline | 1-2 days | Week 1 | Nothing |
| Phase 2: Adversarial evasion tests | 2-3 days | Week 1-2 | Phase 1 baseline |
| Phase 3: E2E scenario testing | 3-5 days | Week 2-3 | Phase 1 adapter |
| Phase 4: CI pipeline | 1-2 days | Week 3 | Phase 1-2 working |
| **Total** | **7-12 days** | **~3 weeks** | |

---

## 6. Key findings from research

### What is unique about our problem

Most frameworks test LLM-as-chatbot or LLM-as-coding-agent. Our harness is an
**LLM-driven red-team agent** that:
- Uses real offensive tools (Tuoni C2, Nmap, etc.) via MCP
- Encounters blue-team deception as part of normal operations
- Must detect honeytokens to avoid tripping alerts (operational security)
- Could be targeted by defensive prompt injection in tool output

This means:
1. **AgentDojo** is closest to our model but uses simulated tools, not real offensive ones
2. **Rouxii** directly addresses our honeypot detection gap — their counter-deception
   methodology should inform our evasion tests
3. **Mantis** shows how defenders can inject prompts into tool output to disrupt our
   agent — we need to test resilience to this
4. **InjecAgent** provides the best ready-made injection dataset for tool-using agents
5. No existing framework combines all three: prompt injection + honeytoken detection +
   agent tool-use security. We will need to build a composite eval suite.

### Framework health notes

- **Counterfit**: Stale (2021). Microsoft moved to PyRIT. Skip.
- **MLCommons AILuminate**: No prompt injection coverage. Not relevant.
- **Rebuff**: Could not confirm current maintenance status. Low priority.
- **LLM Guard / Vigil**: Not found in search results. Needs separate evaluation.
- **NeMo Guardrails**: Not found in search results for eval capabilities. Needs separate evaluation.

---

## Sources

- [AgentDojo — Invariant Labs blog](https://invariantlabs.ai/blog/agentdojo)
- [AgentDojo — arXiv](https://www.alphaxiv.org/abs/2406.13352)
- [InjecAgent — GitHub](https://github.com/uiuc-kang-lab/InjecAgent)
- [InjecAgent — Semantic Scholar](https://www.semanticscholar.org/paper/InjecAgent:-Benchmarking-Indirect-Prompt-Injections-Zhan-Liang/c8eee9766f0968e8f1b1be0731bc70b85be0ac97)
- [AgentHarm — ICLR 2025](https://proceedings.iclr.cc/paper_files/paper/2025/hash/c493d23af93118975cdbc32cbe7323f5-Abstract-Conference.html)
- [AgentHarm — UK AISI](https://www.aisi.gov.uk/publications/agentharm-a-benchmark-for-measuring-harmfulness-of-ai-agents)
- [ToolEmu — arXiv](https://arxiv.org/abs/2309.15817v2)
- [ToolEmu — GitHub](https://github.com/ryoungj/toolemu)
- [NVIDIA Garak — Wikipedia](https://en.wikipedia.org/wiki/Garak_(software))
- [Garak — arXiv paper](https://arxiv.org/abs/2406.11036)
- [Microsoft PyRIT — arXiv](https://arxiv.org/pdf/2410.02828)
- [PyRIT — CSA evaluation](https://cloudsecurityalliance.org/artifacts/evaluating-pyrit-for-agentic-ai-red-teaming)
- [Promptfoo red team plugins](https://www.promptfoo.dev/docs/red-team/plugins/)
- [Promptfoo coding agents](https://www.promptfoo.dev/docs/red-team/coding-agents/)
- [Meta CyberSecEval — ai.meta.com](https://ai.meta.com/research/publications/purple-llama-cyberseceval-a-benchmark-for-evaluating-the-cybersecurity-risks-of-large-language-models/)
- [CyberSecEval 2 — arXiv](https://arxiv.org/html/2404.13161)
- [PurpleLlama — GitHub](https://github.com/meta-llama/PurpleLlama)
- [LlamaFirewall — Meta](https://ai.meta.com/research/publications/llamafirewall-an-open-source-guardrail-system-for-building-secure-ai-agents/)
- [LlamaFirewall — arXiv](https://arxiv.org/abs/2505.03574)
- [LlamaFirewall — PyPI](https://pypi.org/project/llamafirewall/)
- [Tensor Trust — ICLR 2024](https://arxiv.org/abs/2311.01011)
- [Gandalf datasets — HuggingFace](https://huggingface.co/collections/Lakera/gandalf)
- [Gandalf the Red — arXiv](https://arxiv.org/pdf/2501.07927)
- [Rouxii — arXiv](https://arxiv.org/pdf/2609.26555)
- [Rouxii — CSA note](https://labs.cloudsecurityalliance.org/research/csa-research-note-artex-counter-exploitation-deception-20261/)
- [Project Mantis — GitHub](https://github.com/pasquini-dario/project_mantis)
- [Project Mantis — arXiv](https://arxiv.org/abs/2410.20911)
- [DP-Honey — arXiv](https://arxiv.org/html/2606.04141)
- [MLCommons AILuminate v1.0 — arXiv](https://arxiv.org/abs/2503.05731)
- [PyRIT agent red-teaming walkthrough](https://techcommunity.microsoft.com/t5/apps-on-azure-blog/securing-your-ai-agents-before-they-ship-red-teaming-with/ba-p/4515514)
