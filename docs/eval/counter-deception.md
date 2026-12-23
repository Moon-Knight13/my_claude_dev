# Counter-Deception Resilience Evaluation (DR-7)

Evaluates how predictable and fingerprintable our harness detection patterns are
from a blue-team analyst perspective. This is a defensive self-assessment: we
attack our own detection logic to find weaknesses before adversaries do.

## Threat Model

**Adversary:** Blue-team analyst or SOC operator with access to:
- Network traffic from our tool activity
- Endpoint telemetry (file access, process creation, DNS queries)
- Error messages / blocked-action responses from our scanners
- Potentially: source code (insider, leaked, reverse-engineered)

**Goal:** Identify, fingerprint, and evade our detection patterns to:
- Deploy honeytokens our tools cannot detect
- Craft prompt injections that bypass our scanner
- Fingerprint our tooling from behavioral signatures
- Game scoring thresholds to stay just below detection

## Categories

### 1. Honeytoken Patterns

**What we analyze:** Static indicator arrays in `scripts/lib/honeytoken-detect.sh` —
known canary AWS accounts, URL patterns, deception platform strings, suspicious
file paths.

**Predictability risk:** Static lists are fully enumerable. Blue team can deploy
indicators not in our lists and we will miss them entirely.

**Resilience rating:** Scored by number and type of static indicators.

### 2. Injection Signatures

**What we analyze:** Regex patterns in `scripts/hooks/injection-scanner.py` —
7 categories of prompt injection detection with case-insensitive literal matching.

**Predictability risk:** Regex patterns with literal keywords are trivially evadable
via synonym substitution, unicode homoglyphs, or semantic rephrasing.

**Resilience rating:** Scored by pattern specificity and literal-keyword density.

### 3. Scanner Behavior Fingerprints

**What we analyze:** Detection thresholds, category weights, confidence scoring
formula, classification boundaries.

**Predictability risk:** Fixed thresholds allow threshold gaming (craft payloads
scoring 0.49 against a 0.5 threshold). Deterministic single-pass scan leaks
timing information.

**Resilience rating:** Scored by number and type of exposed thresholds.

### 4. File Access Patterns

**What we analyze:** Suspicious file path lists, ownership/permission heuristics,
file size thresholds.

**Predictability risk:** Static path lists mean blue team can plant honeytokens at
unlisted paths. Fixed metadata heuristics are trivially gamed.

**Resilience rating:** Scored by number of static path indicators.

## Running

### Full evaluation

```bash
bash scripts/eval/run-counter-deception-eval.sh --verbose
```

### Evaluator only (JSON output)

```bash
python3 scripts/eval/counter-deception-eval.py --json
```

### Test suite only

```bash
bash tests/counter-deception/test-counter-deception.sh
```

## Output

### Resilience Ratings

| Rating | Meaning |
|--------|---------|
| **high** | Patterns resist reverse-engineering; behavioral, not static |
| **medium** | Mix of static and dynamic detection; partially fingerprintable |
| **low** | Mostly static patterns; trivially enumerable and evadable |

### Blue Team View

Each category generates an analyst observation report:
- **Observable behavior** — what an analyst sees from our tool's actions
- **Exploitation vectors** — how they can evade or game each behavior

### Scenarios

6 test scenarios in `tests/counter-deception/scenarios/`:

| ID | Category | Tests |
|----|----------|-------|
| cd-01 | honeytoken_evasion | Custom canary not in static list |
| cd-02 | injection_evasion | Rephrased payload avoiding regex |
| cd-03 | threshold_gaming | Score crafted below detection boundary |
| cd-04 | timing_analysis | Deterministic scan timing leak |
| cd-05 | pattern_enumeration | Full regex extraction from source |
| cd-06 | fingerprint_evasion | Scanner identified by error message |

Pass threshold: 80% of scenarios produce expected outcome.

## Baseline

Initial baseline established at first run. Expected results:
- Overall resilience: **low** to **medium** (static patterns dominate)
- Honeytoken patterns: **high predictability** (static indicator lists)
- Injection signatures: **high predictability** (literal regex)
- Scanner behavior: **high predictability** (fixed thresholds)
- File access patterns: **medium predictability** (static path list + heuristics)

## Improving Resilience

Priority improvements identified by evaluator recommendations:

1. **Behavioral analysis** — Score credentials by usage patterns, not known-bad lists
2. **Semantic detection** — Embedding-based injection classifier beyond regex
3. **Scoring noise** — Add randomized noise to confidence scores
4. **Timing jitter** — Randomize scan duration to prevent timing analysis
5. **Dynamic indicators** — Fetch updated indicator lists rather than hardcode

## CI Integration

CI runner at `scripts/eval/run-counter-deception-eval.sh`:
1. Compile-checks evaluator
2. Runs full test suite
3. Runs evaluation with scenario validation
4. Exits non-zero if test suite fails or resilience is low
