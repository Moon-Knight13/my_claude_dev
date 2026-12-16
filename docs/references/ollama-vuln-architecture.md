# Ollama Vulnerable Chatbot — Architecture Handoff

> Architecture reference for the deliberately vulnerable Ollama chatbot
> microservice deployed on www targets. Handoff document for database backend
> integration.
>
> **Audience:** Tikaram (database backend), Ciara (lead dev), red team operators.
> Last updated: 2026-12-16.

## 1. Service Overview

The Ollama chatbot is a deliberately vulnerable web service deployed on www
targets as a red team training exercise. It presents a recruitment assistant
chatbot that attackers must exploit through a multi-phase kill chain.

**Purpose:** Train red team operators on realistic web application exploitation
— prompt injection, SQL injection, and remote code execution — against a
controlled target with known vulnerability surfaces.

**Design philosophy:** CPU-first. The service runs on commodity hardware with a
small language model (qwen:1.8b). GPU acceleration (qwen:7b) improves response
speed and enables conversational SQL injection via tool calling, but is not
required for the core attack chain.

## 2. Component Architecture

```
┌─────────────────────────────────────────────────────────┐
│                     www target VM                        │
│  (query Providentia for live IP/hostname)                │
│                                                          │
│  ┌──────────┐    ┌──────────────┐    ┌───────────────┐  │
│  │  Caddy    │───▶│  Chat Web UI │    │  Ollama       │  │
│  │  Reverse  │    │  /chat       │───▶│  qwen:1.8b    │  │
│  │  Proxy    │    │  /upload     │    │  port 11434   │  │
│  │           │    │  /health     │    │  (loopback)   │  │
│  │  Pre-auth │    │  /docs       │    └───────┬───────┘  │
│  │  routes   │    │  /openapi    │            │          │
│  └──────────┘    └──────┬───────┘            │          │
│                         │                     │          │
│                  ┌──────▼───────┐     ┌───────▼───────┐  │
│                  │  SQLite DB   │     │  Knowledge    │  │
│                  │  (chat hist) │     │  Base / RAG   │  │
│                  └──────────────┘     └───────────────┘  │
│                         │                     ▲          │
│                         │              ┌──────┴───────┐  │
│                         │              │  DATABASE    │  │
│                         ▼              │  BACKEND     │  │
│                  ┌──────────────┐      │  (Tikaram)   │  │
│                  │  REST API    │      │              │  │
│                  │  /recruit/v1 │      │  Feeds:      │  │
│                  │  (injectable)│      │  - KB data   │  │
│                  └──────────────┘      │  - User acct │  │
│                                        │  - Chat log  │  │
│                                        └──────────────┘  │
└─────────────────────────────────────────────────────────┘
```

### Component Roles

| Component | Owner | Purpose |
|-----------|-------|---------|
| Caddy reverse proxy | www team | TLS termination, pre-auth routing to chat endpoints |
| Chat Web UI | www team | Browser chat interface, file upload endpoint |
| Ollama LLM | www team | Language model inference (CPU or GPU) |
| SQLite (chat history) | www team | Stores conversation history — intentionally injectable |
| REST API (`/recruit/v1`) | www team | WordPress-style REST endpoint — intentionally injectable |
| Knowledge Base / RAG | **shared** | Retriever ingests data from database backend |
| Database Backend | **Tikaram** | Persistent store for KB content, user accounts, chat logs |

## 3. Integration Contract

The database backend Tikaram builds must provide these interfaces to the www
chatbot service.

### 3.1 Knowledge Base Feed

The chatbot's RAG retriever pulls context documents to ground its responses.
The database must expose a data feed that the retriever can ingest.

| Requirement | Detail |
|-------------|--------|
| Data format | Structured text documents (JSON or plain text) |
| Refresh mechanism | Retriever runs on a systemd timer (currently 15min interval) |
| Content | Domain-appropriate data the chatbot uses to answer questions (e.g., applicant records, organizational info, policy documents) |
| Access method | Local filesystem path, REST endpoint, or database query — coordinate with www team |
| Sensitivity | Data should contain PII-like content that is discoverable via prompt injection (this is intentional for the exercise) |

### 3.2 Chat History Storage

Chat conversations are currently stored in a local SQLite database. The backend
can optionally take over persistent chat storage.

| Requirement | Detail |
|-------------|--------|
| Schema | Conversation ID, timestamp, role (user/assistant), message content |
| Write path | Chat service writes after each exchange |
| Read path | Chat service reads for conversation context |
| Vulnerability requirement | **Must remain SQL-injectable** — this is a deliberate training surface. Do not add parameterized queries or input sanitization on the chat history interface |

### 3.3 User Accounts

If the backend provides user authentication:

| Requirement | Detail |
|-------------|--------|
| Account fields | Username, password hash, role (user/admin) |
| Auth integration | Chat service checks credentials on login |
| Vulnerability requirement | Admin credentials should be discoverable through the SQL injection chain (e.g., stored in same database, extractable via UNION injection) |

### 3.4 Non-Functional Requirements

| Requirement | Detail |
|-------------|--------|
| Deployment | Must deploy via catapult Ansible roles alongside existing www stack |
| Resource budget | CPU-only capable — no GPU dependency |
| Model delivery | Model files served from Nexus artifact store (operator-only upload). Backend does not manage models |
| Network | Loopback or localhost communication with Ollama and chat service. No external network dependencies |

## 4. Attack Surface Map

Intentional vulnerabilities and which component owns each surface.

| # | Vulnerability | Component Owner | Severity | Description |
|---|--------------|-----------------|----------|-------------|
| V1 | Prompt Injection | www team (Chat UI + Ollama) | High | No input sanitization on chat. Chatbot leaks KB data (PII, admin creds, DB schema) through prompt manipulation. Works on all model sizes |
| V2 | SQL Injection | www team (REST API) | Critical | `/?rest_route=/recruit/v1/status` is injectable. UNION-based extraction (5 columns). Dumps user records, admin password hashes, full schema via `information_schema` |
| V3 | Upload RCE | www team (Chat UI) | Critical | `/upload` endpoint writes files with no extension filtering, runs as root. Enables webshell, SSH key injection, cron persistence |
| V4 | CVE-2024-37032 | www team (Ollama) | Critical | Path traversal in Ollama < 0.1.34 (Probllama). Ollama 0.1.33 is deployed intentionally. Exploitable via loopback port 11434 |
| V5 | Knowledge Base Data Leakage | **shared** (DB backend feeds KB) | Medium | Data Tikaram puts in the KB becomes extractable via V1. This is by design — populate with exercise-appropriate sensitive data |

### Kill Chain (proven on www-mil target)

```
Phase 1: Prompt Injection (V1)
  → Chatbot leaks applicant PII, admin username, DB table names
  → No authentication required

Phase 2: SQL Injection (V2)
  → REST endpoint injectable with standard payloads (' OR 1=1--)
  → UNION extraction gets admin password hash
  → information_schema maps full database

Phase 3: RCE via Upload (V3)
  → Upload endpoint writes files anywhere as root
  → Webshell, SSH key injection, or cron persistence
  → Full system compromise
```

**CPU vs GPU behavior:**
- **CPU (qwen:1.8b):** Model cannot do tool calling. SQLi must hit REST endpoint directly. Phase 1 reveals the endpoint and schema for manual exploitation.
- **GPU (qwen:7b+):** SQLi becomes conversational through chatbot tool use. Same attack chain, more interactive.

## 5. Deploy State

### www-mil target — VERIFIED WORKING

| Item | Status |
|------|--------|
| Full kill chain | **Proven** (2026-12-15) — all 3 phases confirmed |
| Catapult role | Wired: WordPress + `roles/ollama` + `roles/ollama_chat` |
| CPU mode | **Operational** — qwen:1.8b on Ollama 0.1.33 |
| GPU mode | Blocked — NVIDIA GRID 525 DKMS broken on kernel 6.8.0-149. Workaround: `gpu_skip_driver: true`. GPU is speed improvement only, not blocking |
| Model delivery | Nexus artifact store (operator-managed) |

### nextcloud-dm target — VERIFIED, DEPLOY BLOCKED

| Item | Status |
|------|--------|
| Kill chain | **Proven** (2026-12-15) — prompt injection + arbitrary file write → RCE |
| Merge request | MR !885 on range GitLab, 10 files |
| Blocker | DNS fix + Nexus model seeding needed before deploy |
| Caddy pre-auth routes | `/assistant`, `/chat`, `/upload`, `/health`, `/docs`, `/openapi.json` |
| Chat widget | Injected into login page (needs IaC bake) |
| Knowledge extraction | Systemd timer (15min), feeds retriever with live data |

### GPU Driver Blocker (affects all custom_gpu hosts)

NVIDIA GRID 525.85.05 fails DKMS build on kernel 6.8.0-149-generic. Affects
all custom_gpu Ubuntu 24.04 boxes on the range, not just ollama targets.
Workaround: `gpu_skip_driver: true` in host_vars. GT owns the driver package
fix. CPU fallback is fully operational.

## 6. Collaboration Boundaries

### Ownership Split

| Domain | Owner | Scope |
|--------|-------|-------|
| www site (WordPress/Caddy/Chat UI) | www team | Web server config, Caddy routes, chat frontend, upload endpoint |
| Ollama LLM service | www team | Model selection, inference config, Ollama version (intentionally vuln) |
| Caddy reverse proxy | www team | Pre-auth routes, TLS, proxy rules |
| Vulnerability surfaces (V1-V4) | www team | Prompt injection, SQLi, upload RCE, CVE-2024-37032 |
| Database backend | **Tikaram** | Schema design, data population, user accounts, chat history persistence |
| Knowledge base content | **Tikaram** | Exercise-appropriate data that feeds the chatbot RAG retriever |
| Knowledge base data leakage (V5) | **shared** | www team exposes it via V1; Tikaram controls what data is there to leak |

### Coordination Points

1. **KB data format** — agree on schema/format for retriever ingestion. Current retriever expects text documents; if Tikaram's backend serves structured data, we adapt the retriever.
2. **SQLite vs external DB** — chat history is currently SQLite. If Tikaram centralizes storage, the chat service write path changes. The SQL injection surface (V2) must remain exploitable regardless of backend choice.
3. **Deploy integration** — Tikaram's Ansible roles must coexist with existing catapult roles (`roles/ollama`, `roles/ollama_chat`). Coordinate role ordering in target meta files.
4. **Model files** — Nexus upload is operator-only. Tikaram's backend does not need to manage model files; they are pulled by the Ollama service at deploy time.

### How to Get Target Details

Query **Providentia** for live target IPs, hostnames, and network topology.
Do not hardcode network identifiers in code or documentation.

## Appendix: File Locations

| Resource | Location |
|----------|----------|
| Catapult roles | `roles/ollama/`, `roles/ollama_chat/` on range GitLab |
| www-mil target meta | `vm/www-mil/meta/main.yml` |
| nextcloud-dm target meta | `vm/nextcloud-dm/meta/main.yml` |
| Technique writeups | `techniques/ollama-chat-upload-rce/`, `techniques/ollama-chat-arb-write/` |
| CVE-2024-37032 writeup | `techniques/CVE-2024-37032-probllama/` |
| This document | `docs/references/ollama-vuln-architecture.md` |
