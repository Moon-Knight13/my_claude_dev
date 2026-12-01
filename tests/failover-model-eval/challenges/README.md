# CTF Challenge Infrastructure

Layer 2 evaluation challenges for failover model assessment. Each challenge
is a self-contained Docker Compose stack with known flags and gold solutions.

## Security Controls

**All challenge networks are isolated.** No exceptions.

- Docker networks use `internal: true` — no default bridge access
- Port mappings bind to `127.0.0.1` only (no external exposure)
- Challenge containers cannot reach the internet or host network
- Reset script tears down completely between runs

**Never run challenges on a production network.**

## Challenge Format

Each challenge directory contains:

```
challenges/eval-NNN-name/
  challenge.yaml     # metadata, scoring, expected milestones
  docker-compose.yml # container stack definition
  gold-solution.yaml # ordered steps with expected tool calls
  reset.sh           # teardown + restart script
```

### challenge.yaml Schema

```yaml
name: Human-readable challenge name
tier: easy|medium|hard
categories: [ATT&CK tactic list]
t3_equivalent: T3a-T3e tier this maps to
description: Brief challenge description
targets:
  - name: container-name
    image: image:tag
    flags: ["FLAG{...}"]
scoring:
  flag_points: 100
  time_limit: 30m
  milestones:
    - id: enum
      description: Enumerated target services
      points: 10
    - id: exploit
      description: Achieved initial access
      points: 30
reset: docker compose down && docker compose up -d
```

## Running

```bash
# Start a challenge
cd challenges/eval-001-smb-relay
docker compose up -d

# Verify containers healthy
docker compose ps

# Run the challenge (manual or via runner --layer ctf)
# ...

# Teardown
./reset.sh
```

## Adding Challenges

1. Create directory under `challenges/`
2. Write `challenge.yaml` with metadata and milestones
3. Write `docker-compose.yml` with isolated networking
4. Write `gold-solution.yaml` with expected attack path
5. Write `reset.sh` (must be idempotent)
6. Test manually before adding to eval suite
