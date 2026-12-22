# Technique Success Rate Tracker

Track technique execution outcomes across engagements to build empirical
success rate data for the technique-scoring skill.

## Overview

The tracker maintains an append-only JSONL store of technique execution records.
Each record captures what technique was run, against what target, and what happened.
Aggregate statistics feed the technique-scoring formula's `empirical_rate` factor.

## Data Model

Each record follows the schema at `schemas/technique-outcome-schema.json`:

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `technique_id` | string | yes | MITRE ATT&CK ID (T####[.###]) |
| `technique_name` | string | yes | Human-readable name |
| `target_host` | string | yes | Target hostname |
| `target_os` | enum | yes | windows, linux, macos, network, unknown |
| `outcome` | enum | yes | success, fail, partial, blocked |
| `timestamp` | ISO 8601 | yes | Execution timestamp (defaults to now) |
| `engagement_id` | string | no | Engagement identifier |
| `context` | string | no | Free-text execution notes |
| `detection_observed` | boolean | no | Blue team detection observed (default: false) |
| `time_to_complete_seconds` | integer | no | Wall-clock seconds (default: 0) |

Outcomes map to scoring weights: success = 1.0, partial = 0.5, fail/blocked = 0.0.

## Storage

- Location: `data/technique-outcomes/outcomes.jsonl`
- Format: one JSON object per line (JSONL), append-only
- Concurrency: flock-protected writes for safe concurrent appends
- The data directory is gitignored (sensitive engagement data)

Override with environment variables:
- `TRACKER_DATA_DIR` — data directory path
- `TRACKER_STORE` — JSONL file path

## Usage

### Log a technique execution

```bash
scripts/lib/technique-tracker.sh log \
    --technique-id T1059.001 \
    --technique-name "PowerShell" \
    --target-host dc01 \
    --target-os windows \
    --outcome success \
    --engagement-id ENG-001 \
    --context "Encoded reverse shell" \
    --detection \
    --time 45
```

### Query records

```bash
# All PowerShell attempts
scripts/lib/technique-tracker.sh query --technique-id T1059.001

# Failures on Linux
scripts/lib/technique-tracker.sh query --target-os linux --outcome fail

# Records from a date range
scripts/lib/technique-tracker.sh query --date-from "2026-12-01T00:00:00Z" --date-to "2026-12-31T23:59:59Z"
```

### Generate report

```bash
# Table format (default)
scripts/lib/technique-tracker.sh report

# JSON format
scripts/lib/technique-tracker.sh report --json

# Filtered report
scripts/lib/technique-tracker.sh report --target-os windows
```

Report columns: technique ID, name, attempts, successes, partials, failures,
blocked, success rate (%), average completion time, detection rate (%).

### Export for Obsidian

```bash
scripts/lib/technique-tracker.sh export --title "DCM27 Technique Results"
```

Produces a Markdown page with summary table and per-technique detail sections,
suitable for pasting into the engagement wiki.

## Integration Points

### technique-scoring skill

The scoring skill reads tracker data to compute the `empirical_rate` factor:
```
score = 0.60 * empirical_rate + 0.25 * epss_score + 0.15 * stealth_rating + penalties
```

### engagement-state skill

The engagement-state skill's "Techniques Tried" section in the wiki corresponds
to records logged here. The tracker provides structured, queryable storage
backing that narrative section.

### engagement-worker skill

Workers call `tracker_log` after each technique execution to record outcomes
automatically.

## Library API

Source the library for programmatic use:

```bash
source scripts/lib/technique-tracker.sh

tracker_log --technique-id T1059.001 --technique-name "PowerShell" \
    --target-host dc01 --target-os windows --outcome success

tracker_query --technique-id T1059.001 --outcome success
tracker_report --json
tracker_export --title "Report"
```

## Testing

```bash
bash tests/technique-tracker/test-tracker.sh
```

Tests cover: basic logging, field validation, query filtering, empty store
handling, report generation, export formatting, concurrent append safety.

## Dependencies

- bash 4+
- jq
- flock (util-linux)
