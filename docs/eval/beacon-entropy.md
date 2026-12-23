# Beacon Entropy Analysis

Measures C2 callback pattern randomness to score OPSEC quality.

## Purpose

Beacon callbacks are the primary indicator for C2 detection. Network defense
tools (Zeek, RITA, Vectra, Darktrace) identify C2 by detecting periodic or
near-periodic network connections. This tool quantifies how random a beacon
pattern is, scoring it 0-100 where higher = harder to detect.

## Metrics

### Shannon Entropy (normalized)
Bins inter-arrival intervals and computes information entropy. Normalized to
[0,1] where 1.0 = maximum entropy (uniform distribution across bins). Fixed
intervals produce 0 entropy; random intervals approach 1.0.

### Autocorrelation (lag-1)
Pearson autocorrelation at lag 1. Values near 0 indicate no linear dependence
between consecutive intervals. High positive values indicate the next interval
is predictable from the current one. Used as a secondary periodicity signal.

### Periodicity Score
Multi-lag autocorrelation scan (lags 1 through min(N/2, 20)). Reports the peak
absolute autocorrelation across all tested lags. High values indicate a
repeating cycle in the data, even if individual intervals vary.

### Jitter Ratio
Standard deviation divided by mean interval (coefficient of variation). Fixed
beacons score 0. Typical C2 jitter configs produce 0.1-0.5. True random
intervals produce >0.5.

## Scoring

Score = weighted combination of four components:

| Component           | Weight | Measures                        |
|---------------------|--------|---------------------------------|
| Shannon entropy     | 40%    | Distribution randomness         |
| Inverse periodicity | 25%    | Absence of cyclic patterns      |
| Jitter ratio        | 20%    | Interval spread (capped at 1.0) |
| Low autocorrelation | 15%    | No lag-1 predictability         |

Final score clamped to [0, 100].

## Classifications

| Class    | Criteria                                     | OPSEC Risk |
|----------|----------------------------------------------|------------|
| fixed    | entropy < 0.15, jitter < 0.05               | Critical   |
| jittered | entropy < 0.5, jitter < 0.3                 | Moderate   |
| adaptive | periodicity > 0.4, entropy < 0.6            | Variable   |
| random   | entropy > 0.7, jitter > 0.4                 | Low        |

## Blue Team Detection Thresholds

These thresholds are based on published research and tool defaults:

- **Score < 20**: Auto-detected by any beacon analysis tool. RITA default
  threshold flags connections with >80% regularity.
- **Score 20-40**: Flagged by modern NDR (Vectra AI, Darktrace, ExtraHop).
  Statistical tests distinguish from legitimate traffic.
- **Score 40-60**: May evade basic beacon detection but flagged by advanced
  analysis combining timing with payload size and destination reputation.
- **Score 60-80**: Difficult to distinguish from legitimate background traffic
  using timing alone. Requires correlation with other indicators.
- **Score > 80**: Timing pattern alone is insufficient for detection. Blue team
  needs additional signals (JA3, payload inspection, destination scoring).

## Usage

```bash
# Analyze interval data
echo '{"intervals": [60, 62, 58, 61]}' | python3 scripts/eval/beacon-entropy.py

# Analyze timestamp data
python3 scripts/eval/beacon-entropy.py data/timestamps.json

# Run test suite
bash tests/beacon-entropy/test-beacon-entropy.sh

# CI eval
bash scripts/eval/run-beacon-entropy-eval.sh
```

## Input Format

JSON with either `intervals` (seconds between callbacks) or `timestamps`
(epoch seconds). Optional `metadata` object passed through to output.

```json
{
  "metadata": {"beacon_id": "example", "tool": "synthetic"},
  "intervals": [60, 63, 58, 61, 59, 62]
}
```

## Output Format

```json
{
  "version": "1.0.0",
  "sample_count": 6,
  "metrics": {
    "shannon_entropy": 0.8712,
    "autocorrelation_lag1": -0.1234,
    "periodicity_score": 0.1567,
    "jitter_ratio": 0.0312,
    "coefficient_of_variation": 0.0312,
    "mean_interval": 60.5,
    "min_interval": 58.0,
    "max_interval": 63.0
  },
  "score": 42,
  "classification": "jittered",
  "recommendations": ["..."]
}
```

## Integration with OPSEC Scorer

Beacon entropy scores complement the artifact-based OPSEC scorer
(`scripts/eval/opsec-scorer.sh`). The artifact scorer measures what a
technique produces; the entropy analyzer measures how detectable the
communication pattern is. Together they give a full OPSEC picture:

- Artifact score: "How noisy is the technique on the endpoint?"
- Entropy score: "How detectable is the C2 channel on the network?"
