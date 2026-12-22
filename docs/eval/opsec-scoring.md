# OPSEC Scoring

Stealth scoring for ATT&CK techniques based on observable artifact profiles.
Each technique is scored 0-100 where **100 = most stealthy**.

## Scoring Model

Each technique produces a set of **artifacts** when executed. Each artifact has:

- **type** — category of observable: `child_process`, `network_connection`, `file_write`, `registry_write`, `event_log`, `memory_artifact`
- **weight** — base noise level (0-10), how significant this artifact is
- **detection_likelihood** — how likely this artifact triggers detection: `low`, `medium`, `high`, `critical`

### Penalty Calculation

```
penalty_per_artifact = weight * detection_multiplier
  where: low=1, medium=2, high=3, critical=4

total_penalty = sum(penalty_per_artifact)
score = max(0, 100 - round(total_penalty / 240 * 100))
```

The max penalty of 240 represents the theoretical worst case: all 6 artifact types at weight 10 with critical detection likelihood (6 * 10 * 4 = 240).

### Score Grades

| Range | Grade | Meaning |
|-------|-------|---------|
| 90-100 | EXCELLENT | Minimal observable artifacts |
| 70-89 | GOOD | Low detection risk |
| 50-69 | MODERATE | Some detection risk |
| 30-49 | RISKY | Likely detected by modern EDR |
| 0-29 | DANGEROUS | Auto-blocked by autonomous EDR |

## Usage

### Score a technique

```bash
scripts/eval/opsec-scorer.sh score --technique-id T1082
scripts/eval/opsec-scorer.sh score --technique-id T1003.001 --json
```

### List catalog

```bash
scripts/eval/opsec-scorer.sh catalog
scripts/eval/opsec-scorer.sh catalog --json --platform windows
```

### Stealth report (ranked)

```bash
scripts/eval/opsec-scorer.sh report
scripts/eval/opsec-scorer.sh report --json --platform linux
```

### Add technique to catalog

```bash
scripts/eval/opsec-scorer.sh add \
    --technique-id T1548.002 \
    --technique-name "Bypass UAC" \
    --platform windows \
    --notes "Various bypass methods" \
    --artifact "registry_write:5:medium:UAC registry modification" \
    --artifact "child_process:6:high:elevated process spawn"
```

Artifact spec format: `type:weight:detection_likelihood[:description]`

### Remove technique

```bash
scripts/eval/opsec-scorer.sh remove --technique-id T1548.002
```

## Catalog

Stored at `data/opsec-scores/catalog.json`. Committed and versioned.
Schema at `schemas/opsec-score-schema.json`.

Bootstrapped from `docs/references/blue-team-detection-matrix.md` — artifact
profiles inferred from product detection capabilities documented there.

### Detection Matrix Mapping

Artifact types map to what EDR products detect:

| Artifact Type | Detected By |
|---------------|------------|
| child_process | All EDR (process tree tracking, behavioral IOAs) |
| network_connection | Cortex XDR (network fusion), firewall products |
| file_write | Carbon Black (reputation), Sophos (ML pre-execution) |
| registry_write | CrowdStrike (behavioral IOAs), Sysmon |
| event_log | Defender (AMSI/ETW), Splunk ES correlation rules |
| memory_artifact | SentinelOne (kernel telemetry), Defender (ETW) |

## Integration with technique-tracker

Pass `--opsec-score` when logging technique executions:

```bash
# Get score first
score=$(scripts/eval/opsec-scorer.sh score --technique-id T1059.001 --json | jq '.score')

# Log with score
scripts/lib/technique-tracker.sh log \
    --technique-id T1059.001 \
    --technique-name "PowerShell" \
    --target-host dc01 \
    --target-os windows \
    --outcome success \
    --context "opsec_score=$score"
```

The `--opsec-score` field is stored in the `context` field for correlation
in reports between technique success rates and stealth profiles.

## Concurrency

Catalog writes use `flock` for safe concurrent access. The entire
read-modify-write cycle is atomic within the lock.

## Tests

```bash
bash tests/opsec-scorer/test-scorer.sh
```
