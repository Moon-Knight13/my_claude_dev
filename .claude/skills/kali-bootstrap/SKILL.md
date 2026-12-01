---
name: kali-bootstrap
description: "Verify Tuoni self-agent on Kali + deploy plugins. Run before engagement, during green-dev phase. Use when operator says 'bootstrap kali', 'check kali', or before first red-team mode switch."
modes: [green-dev, red-team, purple, red-dev]
---

# Kali Bootstrap

Verify Kali spoke is ready for engagement: firewall, SSH, Tuoni API,
self-agent, plugins. Run in green-dev or red-dev mode before switching
to red-team.

## Prerequisites

- `.env` has `SPOKE_KALI_HOST` set
- Host VPN connected to range
- Container firewall initialized (`spoke-firewall.sh` ran at startup)

## SSH vs Tuoni user context

Two users, two paths — do not confuse them:

- **SSH to Kali** (`rt` user): container→kali management path. Uses the
  `kali` SSH alias (configured as `User rt` in `~/.ssh/config`). This is
  NOT outbound from Kali to targets, so `rt` is acceptable here.
- **Tuoni self-agent** (`root`): runs as root on Kali. All commands
  executed through the agent run as root. Per RT-SIG-001, outbound C2
  and lateral movement MUST use `root`, never `rt`-prefixed usernames.

## Procedure

### Step 1: Firewall Check

Verify Kali IP in container allow-list:

```bash
ipset test allowed-domains "$SPOKE_KALI_HOST"
```

If NOT in ipset: run `bash scripts/spoke-firewall.sh` and re-check.
If still failing: check `.env` has correct `SPOKE_KALI_HOST`.

### Step 2: SSH Auth Check

Test SSH authentication to Kali via the configured SSH alias:

```bash
ssh -o BatchMode=yes -o ConnectTimeout=5 kali whoami
```

**Post-deploy password challenge:** After a fresh catapult `host deploy`,
the target may present an initial password challenge that blocks pubkey auth
until completed interactively. Catapult pushes keys via vSphere guest
operations, but the hub's `mcd_hub_frame` key is external to the inventory.
Operator must log in manually first (Guacamole or vSphere console), then
push the hub key with the oneliner below.

If auth fails, distinguish **CTF kali (ours)** from **range kali (shared)**:

#### CTF kali (our infrastructure)

Hub pubkey should already be baked in via Ansible. If missing:

1. Print hub pubkey: `cat ~/.ssh/mcd_hub_frame.pub`
2. Tell operator to run from host:
   ```bash
   # Option A: re-run Ansible (preferred — persists across rebuilds)
   cp ~/.ssh/mcd_hub_frame.pub playbooks/files/mcd_hub_frame.pub
   ansible-playbook -i inventory.ini playbooks/kali-bootstrap.yml --tags ssh-keys
   ```
   ```bash
   # Option B: one-shot manual push (does NOT survive rebuild)
   ssh-copy-id -i ~/.ssh/mcd_hub_frame.pub root@<KALI_IP>
   ```
3. Wait for operator confirmation, then re-check SSH auth.

#### Range kali (cr14 shared infrastructure)

Cannot bake keys — shared box, other teams use it.

1. Print container pubkey: `cat ~/.ssh/id_ed25519.pub`
2. Tell operator the exact command to run on the range kali:
   ```bash
   # Run ON the range kali box (SSH in via another method first):
   echo '<PUBKEY_CONTENT>' >> /home/rt/.ssh/authorized_keys
   ```
   Replace `<PUBKEY_CONTENT>` with output from step 1.
3. Wait for operator confirmation, then re-check SSH auth.

### Step 3: Tuoni API Check

Test Tuoni server is running:

```bash
curl -sk --connect-timeout 5 "https://${SPOKE_KALI_HOST}:${SPOKE_KALI_C2_WEB_PORT:-8443}/api/v1/status"
```

If unreachable: SSH to Kali and check service status. Tuoni runs via
docker-compose at `/srv/tuoni/`:

```bash
ssh kali 'sudo docker ps | grep tuoni'
```

If containers down:
```bash
ssh kali 'cd /srv/tuoni && sudo docker compose up -d'
```

If no docker containers at all, fall back to checking for systemd service
or binary at `/srv/tuoni/tuoni`.

### Step 4: Check for Self-Agent

Use `tuoni_agents_list` to find agent on Kali hostname.

If agent exists:
- Record agent ID
- Skip to Step 6 (verify)

### Step 5: Deploy Self-Agent (if missing)

> **Mode requirement:** Self-agent deploy uses critical Tuoni tools (payload
> create, listener create) gated to offensive modes. Switch to red-team or
> red-dev before this step: `/mode red-dev`. Switch back after deploy completes.

1. List listeners via `tuoni_listeners_list` — find or create HTTPS listener
   on Kali localhost (127.0.0.1)
2. Create payload via `tuoni_payload_create` for Linux/x64
3. Download payload via `tuoni_payload_download` — save to local temp
4. SCP payload to Kali and execute via SSH:
   ```bash
   scp /tmp/payload kali:/tmp/agent && ssh kali 'chmod +x /tmp/agent && nohup /tmp/agent &'
   ```
5. Wait for agent to check in (poll `tuoni_agents_list`)

### Step 6: Verify Self-Agent

Send test commands through tuoni-mcp to Kali self-agent. Use the
standard tuoni-mcp command execution flow:

1. `tuoni_commands_search` — find a shell command (e.g. search "shell" or "execute")
2. `tuoni_command_describe` — get parameter schema
3. `tuoni_command_prepare` — validate with test command (`whoami`)
4. `tuoni_operation_execute` — run on Kali self-agent
5. `tuoni_command_get` — poll until result arrives

Verify:
- `whoami` returns `root`
- `ip addr` shows IP matching `SPOKE_KALI_HOST`
- `which nmap` confirms tools available

### Step 7: Deploy Plugins

Check tuoni-plugins are loaded:

```bash
bash scripts/deploy-tuoni-plugins.sh --check-only
```

If modules missing, deploy automatically:

```bash
bash scripts/deploy-tuoni-plugins.sh
```

This clones `Moon-Knight13/tuoni-plugins` (branch `refactor/overhaul-v2`),
runs `build_scripts.py` to inline shared code, SCPs built scripts to Kali
`/srv/tuoni/data/scripts/`, restarts tuoni-server, and verifies.

If GitHub access unavailable (disconnected range), deploy from backup:
- Backups live at `/srv/tuoni/data/scripts.bak.*` on Kali
- Restore: `ssh kali "sudo cp /srv/tuoni/data/scripts.bak.<timestamp>/tuoni_*.py /srv/tuoni/data/scripts/"`

Verify 16 TSE DynamicAlias modules available (see tuoni-plugins README
for full list: host-id, net-recon, vuln-assess, lateral-move, lateral-wmi,
get-system, persist-swarm, cred-dump, ad-enum, agent-watcher, collect-intel,
ioc-cleanup, log-clear, exfil-stage, payload-gen, route-hijack).

### Step 7.5: Tool Verification and Install

Verify and install all required engagement tools on Kali. Run checks via
SSH (`ssh kali '...'`) or via tuoni self-agent if available.

#### System binaries (apt-installable)

Check each binary with `which`:

```bash
for tool in nmap hydra smbclient impacket-secretsdump impacket-wmiexec impacket-psexec impacket-smbexec impacket-ntlmrelayx impacket-getTGT impacket-getST impacket-GetNPUsers impacket-GetUserSPNs xfreerdp3 crackmapexec netexec rpcclient enum4linux medusa sshpass chisel ligolo-proxy ligolo-agent evil-winrm bloodhound-python; do
  which "$tool" 2>/dev/null && echo "PRESENT: $tool" || echo "MISSING: $tool"
done
```

Install missing system tools via apt (group by package):

| Binary | Package |
|--------|---------|
| nmap | nmap |
| hydra | hydra |
| smbclient, rpcclient | smbclient |
| impacket-secretsdump, impacket-wmiexec, impacket-psexec, impacket-smbexec, impacket-ntlmrelayx, impacket-getTGT, impacket-getST, impacket-GetNPUsers, impacket-GetUserSPNs | impacket-scripts |
| xfreerdp3 | freerdp3-x11 |
| crackmapexec | crackmapexec |
| netexec | netexec |
| enum4linux | enum4linux |
| medusa | medusa |
| sshpass | sshpass |
| chisel | chisel |
| ligolo-proxy, ligolo-agent | ligolo-ng |
| evil-winrm | evil-winrm |
| bloodhound-python | bloodhound |

If any missing:
```bash
sudo apt-get update && sudo apt-get install -y <missing-packages>
```

Re-verify after install. If a tool still missing, report to operator — may
need manual install or Kali repo refresh.

#### pipx tools

These install to `~/.local/bin/`. Check with full path if not in root PATH:

```bash
for tool in mitm6 coercer certipy-ad; do
  which "$tool" 2>/dev/null || test -x "$HOME/.local/bin/$tool" && echo "PRESENT: $tool" || echo "MISSING: $tool"
done
```

Install missing:

| Command | pipx package |
|---------|-------------|
| mitm6 | mitm6 |
| coercer | coercer |
| certipy-ad | certipy-ad |

```bash
pipx install <package>
```

If pipx not installed: `sudo apt-get install -y pipx`

#### Manual binaries (/opt or /usr/local/bin)

Check kerbrute:
```bash
which kerbrute 2>/dev/null || test -x /usr/local/bin/kerbrute && echo "PRESENT: kerbrute" || echo "MISSING: kerbrute"
```

Install kerbrute if missing:
```bash
cd /opt && sudo curl -sLO "$(curl -sL https://api.github.com/repos/ropnop/kerbrute/releases/latest | python3 -c 'import sys,json; [print(a["browser_download_url"]) for a in json.load(sys.stdin)["assets"] if "linux_amd64" in a["name"]]')"
sudo chmod +x /opt/kerbrute_linux_amd64
sudo ln -sf /opt/kerbrute_linux_amd64 /usr/local/bin/kerbrute
```

#### Python packages

Check via import:

```bash
python3 -c "import pexpect; print('PRESENT: pexpect')" 2>/dev/null || echo "MISSING: pexpect"
python3 -c "import paramiko; print('PRESENT: paramiko')" 2>/dev/null || echo "MISSING: paramiko"
python3 -c "import pymodbus; print('PRESENT: pymodbus')" 2>/dev/null || echo "MISSING: pymodbus"
python3 -c "import scapy; print('PRESENT: scapy')" 2>/dev/null || echo "MISSING: scapy"
```

Install missing (use `--break-system-packages` on Kali with PEP 668):
```bash
sudo pip3 install --break-system-packages <missing-packages>
```

#### Nmap NSE scripts (OT/SCADA)

Verify modbus/s7/enip scripts present:
```bash
ls /usr/share/nmap/scripts/modbus* /usr/share/nmap/scripts/s7-info* /usr/share/nmap/scripts/enip* 2>/dev/null && echo "PRESENT: OT NSE scripts" || echo "MISSING: OT NSE scripts"
```

If missing, update NSE database:
```bash
sudo nmap --script-updatedb
```

#### Pivoting tools

Check tunnel/proxy binaries:

```bash
for tool in chisel ligolo-agent ligolo-proxy; do
  which "$tool" 2>/dev/null && echo "PRESENT: $tool" || echo "MISSING: $tool"
done
```

Install missing:

| Binary | Install method |
|--------|---------------|
| chisel | Download from github.com/jpillora/chisel/releases, place in /usr/local/bin |
| ligolo-agent, ligolo-proxy | Download from github.com/nicocha30/ligolo-ng/releases, place in /usr/local/bin |

These are static Go binaries — download the linux-amd64 release asset, chmod +x,
move to /usr/local/bin.

#### Active Directory tools

Check AD engagement binaries and Python packages:

```bash
for tool in kerbrute evil-winrm; do
  which "$tool" 2>/dev/null && echo "PRESENT: $tool" || echo "MISSING: $tool"
done
python3 -c "import certipy; print('PRESENT: certipy-ad')" 2>/dev/null || echo "MISSING: certipy-ad"
python3 -c "import bloodhound; print('PRESENT: bloodhound-python')" 2>/dev/null || echo "MISSING: bloodhound-python"
python3 -c "import mitm6; print('PRESENT: mitm6')" 2>/dev/null || echo "MISSING: mitm6"
python3 -c "import coercer; print('PRESENT: coercer')" 2>/dev/null || echo "MISSING: coercer"
```

Install missing:

| Tool | Install method |
|------|---------------|
| kerbrute | Download from github.com/ropnop/kerbrute/releases, place in /usr/local/bin |
| evil-winrm | `gem install evil-winrm` |
| certipy-ad | `pip3 install certipy-ad` |
| bloodhound-python | `pip3 install bloodhound` |
| mitm6 | `pip3 install mitm6` |
| coercer | `pip3 install coercer` |

#### OT / ICS tools

Check OT protocol libraries:

```bash
python3 -c "import pymodbus; print('PRESENT: pymodbus')" 2>/dev/null || echo "MISSING: pymodbus"
```

Install missing:
```bash
pip3 install pymodbus
```

#### Full impacket suite

Verify full impacket is installed (not just impacket-scripts package):

```bash
python3 -c "import impacket; print(f'PRESENT: impacket {impacket.version.VER_MINOR}')" 2>/dev/null || echo "MISSING: impacket (full)"
for tool in impacket-getTGT impacket-getST impacket-GetNPUsers impacket-GetUserSPNs impacket-ntlmrelayx impacket-smbserver; do
  which "$tool" 2>/dev/null && echo "PRESENT: $tool" || echo "MISSING: $tool"
done
```

If missing or incomplete:
```bash
pip3 install impacket
```

#### Tuoni docker-compose health

Verify Tuoni stack is running via docker-compose:

```bash
ssh kali 'cd /srv/tuoni && docker compose ps --format json 2>/dev/null || docker-compose ps 2>/dev/null'
```

Expected: tuoni-server and tuoni-db containers running. If not:
```bash
ssh kali 'cd /srv/tuoni && docker compose up -d'
```

#### Custom tools (environment-dependent)

Check for `icmp_c2.py`:
```bash
test -f /opt/tools/icmp_c2.py && echo "PRESENT: icmp_c2.py" || echo "MISSING: icmp_c2.py"
```

If missing and environment requires it: SCP from deploy infrastructure or
notify operator. Not all environments use this tool — skip if not in
engagement plan.

#### Reporting

Print summary table:

```
Tool Verification Summary
─────────────────────────
System:    PRESENT: nmap, hydra, smbclient, ...
Pivoting:  PRESENT: chisel, ligolo-agent, ligolo-proxy
AD:        PRESENT: kerbrute, evil-winrm, certipy-ad, bloodhound-python, mitm6, coercer
Impacket:  PRESENT: full suite (getTGT, getST, GetNPUsers, ...)
OT:        PRESENT: pymodbus
Tuoni:     HEALTHY: server + db containers running
Python:    PRESENT: pexpect, paramiko
─────────────────────────
MISSING:   <none> | <list>
INSTALLED: <list of tools installed this run>
FAILED:    <list of tools that could not be installed>
```

If any tool in FAILED: warn operator and do NOT proceed to Step 8 until
operator acknowledges. Missing tools degrade engagement capability.

### Step 8: Record State

Update engagement YAML:
```yaml
kali_agent_id: <agent-id-from-step-4-or-5>
```

If no engagement YAML exists: print agent ID for operator to record.

## Exit Criteria

All must be true:
- [ ] Kali IP in container firewall
- [ ] SSH auth working (key accepted)
- [ ] Tuoni running (docker-compose or systemd) and API responding
- [ ] Self-agent connected and executing commands
- [ ] tuoni-plugins loaded (14+ modules)
- [ ] System tools verified (nmap, hydra, smbclient, impacket full suite, xfreerdp3, crackmapexec/netexec, rpcclient, enum4linux, medusa, sshpass)
- [ ] Pivoting tools verified (chisel, ligolo-agent, ligolo-proxy)
- [ ] AD tools verified (kerbrute, evil-winrm, certipy-ad, bloodhound-python, mitm6, coercer)
- [ ] Full impacket verified (secretsdump, wmiexec, psexec, smbexec, ntlmrelayx, getTGT, getST, GetNPUsers, GetUserSPNs)
- [ ] Python packages verified (pexpect, paramiko, pymodbus, scapy)
- [ ] OT/SCADA: nmap NSE scripts for modbus/s7/enip present
- [ ] Tuoni docker-compose stack healthy
- [ ] Agent ID recorded in engagement YAML
