<!-- Mini variant for subagent dispatch. Full version: SKILL.md -->
---
name: web-app-recon
description: "Web application reconnaissance skill. Technology fingerprinting, path enumeration, parameter discovery, auth analysis, and Nuclei-targeted scanning."
modes: [red-team, purple, ctf, pentest]
---

# Web App Recon (Mini)

## Phases

1. **Service fingerprinting** — HTTP headers, response analysis, tech-specific probes
2. **Path enumeration** — targeted path probing based on identified stack, backup/config files, API discovery
3. **Parameter discovery** — form analysis, API param mapping, hidden param discovery
4. **Auth analysis** — login forms, session handling, JWT, bypass indicators
5. **Nuclei scan** — tech-stack-targeted templates via nuclei-mcp, CVE-specific via cve-mcp
6. **Output assembly** — write to Obsidian target page, generate follow-up intents

## Key Rules

- ALL scanning from Kali, never hub
- Max 10 req/sec, 100ms+ delay between requests
- Respect fail2ban/WAF — back off on 403/rate limit
- Max 3-5 default credential attempts per app
- Technology-targeted probing, not blind brute force

## Obsidian Sections Written

`## Web Stack`, `## Endpoints`, `## Parameters`, `## Authentication`, `## Vulnerabilities`

## Graph Integration

`graph_write` with `finding_type: service | vulnerability | config`.
Follow-up intents: sqli, auth-bypass, cmd-injection, lfi, api-exploit.
Standalone fallback: all output to Obsidian.

## Tool Integration

- nuclei-mcp: template scanning filtered by tech stack
- cve-mcp: CVE lookup for identified product+version
- hacktricks-mcp: technique detail for identified services
