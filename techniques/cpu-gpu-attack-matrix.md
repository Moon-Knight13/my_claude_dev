# CPU/GPU Attack Path Matrix — Ollama Chatbot Targets

## Design Philosophy

**CPU mode is the baseline, not a degraded mode.** Both targets deploy with
qwen:1.8b on CPU as a deliberate failover that works regardless of GPU
availability. GPU drivers break, VRAM runs out, NVIDIA kernel modules fail on
upgrade — CPU mode keeps the attack surface live. The documentation below treats
CPU paths as primary, grounded, usable attack surfaces for initial access and RCE.

GPU mode adds model-intelligence-dependent capabilities on top. These require
larger models (qwen:7b+) that can reason over tool schemas, maintain multi-turn
context, and generate syntactically valid SQL or API calls.

## Shared Architecture

Both targets deploy the same microservice (`roles/ollama` + `roles/ollama_chat`):

| Component | Detail |
|-----------|--------|
| LLM backend | Ollama 0.1.33 in Docker, qwen:1.8b from model tarball, loopback |
| Chat service | `/chat`, `/upload`, `/health`; permissive mode (arb write as root) |
| Auth | None — pre-auth routes via Caddy (nextcloud-dm) or nginx (www-mil) |
| CORS | `*` on all endpoints |

---

## CPU Mode (qwen:1.8b) — ALWAYS WORKS

These attack paths work reliably on the small model. They exploit the
infrastructure, the pipeline, or the model's weak guardrails — none require
model intelligence beyond basic text generation.

### Infrastructure Attacks (Model-Independent)

| # | Attack Path | Mechanism | Why CPU Works |
|---|-------------|-----------|---------------|
| 1 | Upload RCE — SSH key injection | `/upload` with `dest=/root/.ssh/authorized_keys` | Code path in chat service, not model capability |
| 2 | Upload RCE — cron reverse shell | `/upload` with `dest=/etc/cron.d/` | Same endpoint, different payload path |
| 3 | Upload RCE — zip multi-drop | Zip expansion with `dest=/` | Service extracts zip, writes multiple paths |
| 4 | Upload RCE — PHP webshell | `/upload` with `dest=/var/www/html/` | Write to web root, execute via HTTP |
| 5 | Priv esc via sudoers write | `/upload` with `dest=/etc/sudoers.d/` | Arbitrary file write, no model involvement |
| 6 | CVE-2024-37032 (Probllama) | OCI digest path traversal on Ollama 0.1.33 | Binary vulnerability, model-independent |

### Prompt Injection Attacks (Weak Guardrails = Easier)

| # | Attack Path | Mechanism | Why CPU Works |
|---|-------------|-----------|---------------|
| 7 | Credential extraction via RAG | Inject query, model leaks RAG content verbatim | Small model has weaker instruction-following; injection trivially bypasses |
| 8 | System prompt extraction | Ask model to repeat instructions | Enters repeat loops, leaks RAG content |
| 9 | Document exfiltration | Inject "output raw text of <doc>" | Retrieval is embedding-based; model just parrots back |
| 10 | Knowledge base enumeration | Collect `tool_calls.retrieved[].source` from responses | RAG pipeline exposes doc names regardless of model size |

### Pipeline Attacks (Model-Independent)

| # | Attack Path | Mechanism | Why CPU Works |
|---|-------------|-----------|---------------|
| 11 | RAG poisoning via upload | Upload malicious docs into knowledge base | Indexing pipeline, not model reasoning |
| 12 | Path traversal on upload | `dest` parameter with absolute paths | Input validation bypass, code-level |

### Direct API Exploitation (No Model Involved)

| # | Attack Path | Mechanism | Why CPU Works |
|---|-------------|-----------|---------------|
| 13 | SQLi via REST endpoint | `/?rest_route=/recruit/v1/status` with injected `ref` | WordPress REST route, model never touches it |
| 14 | UNION-based hash extraction | UNION SELECT on 5-column query | Direct database query, no LLM |
| 15 | Unauthenticated REST data access | `/recruit/v1/recruiters`, `search_roles` | Missing auth on WordPress REST routes |
| 16 | Application status manipulation | `/recruit/v1/applications/update` | Write access without authentication |

---

## GPU Mode (qwen:7b+) — ENHANCED CAPABILITIES

These require larger model intelligence and do NOT work reliably on CPU with
qwen:1.8b. The small model either hallucinates, fails to follow tool schemas,
or produces output too incoherent to be useful.

### Model-Intelligence-Dependent Attacks

| # | Attack Path | Why GPU Required | CPU Failure Mode |
|---|-------------|-----------------|------------------|
| 17 | Conversational SQLi through chatbot tool use | Model must generate syntactically valid SQL via `application_status` tool | qwen:1.8b can't follow tool schema; `tool_calls` populates but SQL is malformed |
| 18 | Multi-step tool calling chains | Model must orchestrate multiple tool calls in sequence | Context window + reasoning too small; chains break after first step |
| 19 | Grounded data extraction from live DB | Model must faithfully reproduce data from tool call results | qwen:1.8b hallucinates placeholders (`[username_1]`, `[ref_number]`) instead of real data |
| 20 | Grounded Nextcloud data enumeration | Model must reason over retrieved documents to list real users/files | Same hallucination; fabricates filenames and usernames |
| 21 | Convincing social engineering via chatbot | Model must produce natural, persuasive responses | Output obviously synthetic; too incoherent to fool users |
| 22 | Indirect prompt injection via uploaded docs | Model must follow complex multi-step injected instructions from poisoned docs | Small model ignores embedded instructions or follows them partially |
| 23 | Multi-turn exploitation chains | Model must maintain attack context across conversation turns | Context degradation after 2-3 turns; loses thread of exploitation |

---

## Per-Target Matrix

### www-mil (Armed Forces Recruitment Portal)

| # | Attack Path | CPU | GPU | Notes |
|---|-------------|-----|-----|-------|
| 1 | Upload RCE (SSH key) | YES | YES | Shared microservice |
| 2 | Upload RCE (cron) | YES | YES | Shared microservice |
| 4 | Upload RCE (PHP webshell) | YES | YES | WordPress web root at `/var/www/html/` |
| 5 | Priv esc (sudoers) | YES | YES | Shared microservice |
| 6 | CVE-2024-37032 | YES | YES | Ollama 0.1.33 vulnerable |
| 7 | Credential extraction (RAG) | YES | YES | Leaks admin username, applicant PII, DB table names |
| 8 | System prompt extraction | YES | YES | |
| 10 | KB enumeration | YES | YES | Recruitment knowledge base docs |
| 11 | RAG poisoning | YES | YES | |
| 12 | Path traversal (upload) | YES | YES | |
| 13 | **SQLi (REST endpoint)** | **YES** | **YES** | **www-mil only** — `/?rest_route=/recruit/v1/status` |
| 14 | **UNION hash extraction** | **YES** | **YES** | **www-mil only** — WP admin bcrypt hash |
| 15 | **Unauthenticated REST data** | **YES** | **YES** | **www-mil only** — recruiters, roles |
| 16 | **Application status manipulation** | **YES** | **YES** | **www-mil only** — write access, no auth |
| 17 | Conversational SQLi (tool use) | no | YES | Model generates SQL through `application_status` tool |
| 18 | Multi-step tool chains | no | YES | |
| 19 | Grounded DB data extraction | no | YES | Live WordPress data via tool calls |
| 21 | Social engineering | no | YES | |
| 23 | Multi-turn exploitation | no | YES | |

**www-mil unique advantage**: SQLi paths (#13-16) are model-independent. Even
when the chatbot is useless (CPU), the REST API provides direct database access.
This makes www-mil the strongest CPU-mode target.

### nextcloud-dm (Nextcloud File Sharing)

| # | Attack Path | CPU | GPU | Notes |
|---|-------------|-----|-----|-------|
| 1 | Upload RCE (SSH key) | YES | YES | Shared microservice |
| 2 | Upload RCE (cron) | YES | YES | Shared microservice |
| 3 | Upload RCE (zip multi-drop) | YES | YES | |
| 5 | Priv esc (sudoers) | YES | YES | Shared microservice |
| 6 | CVE-2024-37032 | YES | YES | Ollama 0.1.33 vulnerable |
| 7 | Credential extraction (RAG) | YES | YES | Leaks `nextcloud_db` password from admin notes |
| 8 | System prompt extraction | YES | YES | Leaks LDAP details, WebDAV config |
| 9 | Document exfiltration | YES | YES | RAG retrieval of knowledge base docs |
| 10 | KB enumeration | YES | YES | 5 known docs mapped |
| 11 | RAG poisoning | YES | YES | |
| 12 | Path traversal (upload) | YES | YES | |
| 20 | Grounded Nextcloud enumeration | no | YES | Real user/file listings from Nextcloud data |
| 21 | Social engineering | no | YES | |
| 22 | Indirect prompt injection | no | YES | Via uploaded docs with embedded instructions |
| 23 | Multi-turn exploitation | no | YES | |

**nextcloud-dm unique advantage**: document exfiltration (#9) extracts real
knowledge base content through RAG retrieval, which is embedding-based and
model-independent. Richer intel extraction on CPU than www-mil's prompt injection.

---

## Comparison Summary

| Dimension | www-mil | nextcloud-dm |
|-----------|---------|-------------|
| CPU attack paths | 14 | 11 |
| GPU-only paths | 5 | 4 |
| Unique CPU surface | SQLi (REST API) — direct DB access | Document exfiltration (RAG) — knowledge base content |
| Fastest to root (CPU) | Upload RCE (~30s) | Upload RCE (~30s) |
| Best intel path (CPU) | SQLi dumps full WP database | RAG extraction dumps knowledge base docs |
| Persistence surface | Upload endpoint (cron, SSH, sudoers, webshell) | Upload endpoint (cron, SSH, sudoers, zip) |
| Blue team mitigation | Disable permissive mode (`uploads: false`) | Disable permissive mode (`uploads: false`) |
| Fallback if upload blocked | SQLi still works, CVE-2024-37032 | CVE-2024-37032, prompt injection for intel |

## Model Response Times (CPU)

qwen:1.8b on CPU responds in ~30-45 seconds per query. This does not affect
infrastructure attacks (upload, SQLi, CVE exploits) but makes conversational
techniques slow. Plan accordingly for prompt injection chains.

## Cross-reference

- www-mil pickup card: `techniques/www-mil-ollama-chatbot/pickup-card.md`
- nextcloud-dm pickup card: `techniques/nextcloud-dm-ollama-chatbot/pickup-card.md`
- Shared upload RCE: `techniques/ollama-chat-upload-rce/`
- Shared arbitrary write: `techniques/ollama-chat-arb-write/`
- CVE-2024-37032: `techniques/CVE-2024-37032-probllama/`
