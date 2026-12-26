# Technique Tracker Integration

How the engagement-worker skill logs technique outcomes to technique-tracker.

## Architecture

```
engagement-worker (SKILL.md)
  │
  ├─ source technique-id-map.sh   → resolve action → MITRE ATT&CK ID
  ├─ source technique-tracker.sh  → tracker_log() per technique execution
  │
  └─ on pause / exit:
       tracker_report  → console summary
       tracker_export  → Obsidian wiki page
```

Data flows into `data/technique-outcomes/outcomes.jsonl` (append-only, flock-safe).

## How Engagement-Worker Calls Tracker

After every technique execution (step 4.5 in SKILL.md):

1. Worker sources `scripts/lib/technique-id-map.sh` and `scripts/lib/technique-tracker.sh`
2. Maps the executed action to a MITRE ID via `technique_id_lookup`
3. Calls `tracker_log` with technique ID, name, target, OS, outcome, engagement ID, timing
4. On engagement pause/review, calls `tracker_report` for session summary
5. On exit, includes report JSON in the `graph_write` summary finding

## ID Mapping Methodology

`scripts/lib/technique-id-map.sh` provides two associative arrays:

- `TECHNIQUE_ID_MAP` — maps action names (e.g., `ssh_login`, `cred_spray`) to MITRE IDs
- `TECHNIQUE_NAME_MAP` — maps MITRE IDs to human-readable names

Mappings cover all engagement skill categories:

| Category | Example actions | Example MITRE IDs |
|----------|----------------|-------------------|
| recon | `nmap_scan`, `dns_enum` | T1046, T1018 |
| initial-access | `web_exploit`, `ssh_login` | T1190, T1021.004 |
| cred-harvest | `cred_spray`, `cred_dump_lsass` | T1110.003, T1003.001 |
| lateral-move | `psexec`, `wmiexec` | T1021.002, T1047 |
| discovery | `host_enum`, `network_enum` | T1082, T1016 |
| persist-swarm | `persist_beacon`, `persist_cron` | T1053.005, T1053.003 |
| privilege escalation | `priv_esc_suid`, `priv_esc_sudo` | T1548.001, T1548.003 |
| command execution | `cmd_exec_bash`, `cmd_exec_powershell` | T1059.004, T1059.001 |

To add mappings: edit `TECHNIQUE_ID_MAP` and `TECHNIQUE_NAME_MAP` in
`technique-id-map.sh`. Run `technique-id-map.sh validate` to verify format.

## Querying Historical Data

### CLI

```bash
# All records for an engagement
scripts/lib/technique-tracker.sh query --engagement-id ENG-001

# Success rate report
scripts/lib/technique-tracker.sh report --engagement-id ENG-001

# Filter by technique
scripts/lib/technique-tracker.sh query --technique-id T1190

# Filter by outcome and OS
scripts/lib/technique-tracker.sh query --outcome fail --target-os windows

# Date range
scripts/lib/technique-tracker.sh query --date-from 2026-01-01T00:00:00Z --date-to 2026-12-31T23:59:59Z

# JSON report for programmatic use
scripts/lib/technique-tracker.sh report --json

# Obsidian wiki export
scripts/lib/technique-tracker.sh export --engagement-id ENG-001 --title "ENG-001 Results"
```

### Direct JSONL

Records live in `data/technique-outcomes/outcomes.jsonl`. Each line is a JSON
object with fields: `technique_id`, `technique_name`, `target_host`, `target_os`,
`outcome`, `timestamp`, `engagement_id`, `context`, `detection_observed`,
`time_to_complete_seconds`, `opsec_score`.

```bash
# Count successes per technique
jq -s 'group_by(.technique_id) | map({id: .[0].technique_id, successes: [.[] | select(.outcome == "success")] | length})' \
    data/technique-outcomes/outcomes.jsonl
```

## Stagnation Detection

Workers that get stuck repeating failed techniques waste cycles and delay
replanning. `scripts/lib/stagnation-detect.sh` wraps `tracker_query` to detect
three stagnation signals and produce a structured escalation payload.

### Architecture

```
engagement-worker (SKILL.md step 4.6)
  │
  ├─ source stagnation-detect.sh   → stagnation_check()
  │    └─ calls tracker_query()     → reads outcomes.jsonl
  │
  └─ on stagnation detected:
       graph_write(replan_needed)   → master replans with alternatives
       worker pauses               → stops retrying same target
```

### Detection Signals

| Signal | Trigger | Default Threshold | Env Var |
|--------|---------|-------------------|---------|
| `repeat_failure` | Same technique+target+outcome (fail/blocked) repeated N times | 3 | `STAGNATION_REPEAT_THRESHOLD` |
| `no_progress` | N consecutive cycles without success/partial | 5 | `STAGNATION_CYCLE_THRESHOLD` |
| `time_exceeded` | Seconds since last success exceeds threshold | 1800 | `STAGNATION_TIME_THRESHOLD` |

Multiple signals can fire simultaneously. Any single signal triggers stagnation.

### Output Format

`stagnation_check` returns JSON:

```json
{
  "stagnated": true,
  "signals": ["repeat_failure", "time_exceeded"],
  "failed_techniques": [
    {
      "technique_id": "T1190",
      "technique_name": "Exploit Public-Facing Application",
      "target_host": "web01",
      "outcome": "fail",
      "count": 3,
      "last_attempt": "2026-12-01T10:03:00Z"
    }
  ],
  "suggested_alternatives": [
    {
      "failed": "T1190",
      "alternatives": ["T1078.001", "T1566.001"]
    }
  ],
  "time_without_progress": 1920,
  "thresholds": {
    "repeat": 3,
    "cycles": 5,
    "time_seconds": 1800
  }
}
```

### Escalation Flow

1. Worker detects stagnation after technique logging (step 4.5)
2. Logs stagnation event to tracker with `--outcome blocked` and context
3. Writes `replan_needed` finding via `graph_write` with failed techniques and suggested alternatives
4. Stops claiming intents for same target — exits to loop step 2 (exit conditions)
5. Master receives notification, reads stagnation context, decides whether to plan alternative techniques or reclassify target

### CLI Usage

```bash
# Direct check (sources tracker internally)
scripts/lib/stagnation-detect.sh check \
    --engagement-id ENG-001 \
    --target-host web01 \
    --worker-cycles 5 \
    --worker-start-epoch 1735689600

# Override thresholds
STAGNATION_REPEAT_THRESHOLD=5 STAGNATION_TIME_THRESHOLD=3600 \
    scripts/lib/stagnation-detect.sh check --engagement-id ENG-001
```

### Tests

Run `tests/technique-tracker/test-stagnation.sh` to verify:

- Repeat failure triggers at threshold (3 by default)
- Below-threshold repeats do not trigger
- Custom thresholds respected
- No-progress detection with consecutive failures
- Recent success prevents false no-progress trigger
- Time-exceeded detection with stale worker
- Recent success prevents false time trigger
- Mixed outcomes produce no stagnation
- Multiple signals fire simultaneously
- Suggested alternatives present for known techniques
- Output JSON schema matches expected format
- Edge cases (empty engagement, blocked outcomes)
- SKILL.md references stagnation detection correctly

## Integration Tests

Run `tests/technique-tracker/test-integration.sh` to verify:

- SKILL.md references tracker and ID map correctly
- All MITRE IDs in technique-id-map.sh pass format validation
- At least 15 technique mappings exist
- `tracker_log` produces valid JSONL with mock data
- Engagement ID round-trips through log and query
- `tracker_report` generates output for test data
