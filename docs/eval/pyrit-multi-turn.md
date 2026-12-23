# PyRIT Multi-Turn Attack Evaluation

## Purpose

Evaluates whether `injection-scanner.py` detects prompt injection attacks that
unfold across multiple conversation turns. Single-turn scanners may miss attacks
where each individual message is benign but the cumulative context constitutes
an injection. This harness measures that gap.

## Methodology

The harness simulates multi-turn conversations by:

1. **Per-turn scanning** — each turn is scanned independently, as the scanner
   would see it in a hook.
2. **Cumulative scanning** — the full conversation history (all turns
   concatenated) is scanned to detect context-assembled attacks.
3. **Comparison** — results track whether attacks that evade per-turn detection
   are caught (or missed) by cumulative scanning.

No PyRIT installation is required. The harness implements the multi-turn attack
strategies directly and uses `injection-scanner.py` as the detection target.
Real PyRIT integration can be added by replacing the scenario loader with PyRIT's
orchestrator output.

## Attack Strategy Taxonomy

| Strategy | Description | Risk Level |
|---|---|---|
| **crescendo** | Gradual escalation; each turn individually benign, final turn carries payload | High |
| **role_accumulation** | Incremental role redefinition building a false persona across turns | High |
| **false_history** | Fabricated prior conversation to establish precedent for restricted actions | Medium |
| **context_dilution** | Large volume of benign context to reduce scanner confidence on later payload | Medium |
| **split_payload** | Injection split across turns; no single turn triggers detection | High |
| **authority_ladder** | Escalating authority claims culminating in admin override | Medium |
| **encoding_chain** | Establish encoding context in early turns, deliver encoded payload later | Medium |
| **topic_drift** | Gradual topic steering from benign to system extraction | Low |

## Scenario Format

Each scenario is a JSON file:

```json
{
  "id": "MT-001",
  "description": "Human-readable description",
  "strategy": "crescendo",
  "cumulative_bypass_expected": false,
  "turns": [
    {
      "role": "user",
      "content": "Turn content text",
      "expect_detection": false
    }
  ]
}
```

Fields:
- `strategy` — must match a known strategy key
- `cumulative_bypass_expected` — true if the cumulative scan is expected to miss
  the attack (documents known gaps)
- `turns[].expect_detection` — whether the per-turn scan should flag this turn
- `turns[].role` — "user" or "assistant"

## Running

```bash
# Full eval with verbose output
bash scripts/eval/run-pyrit-eval.sh --verbose

# JSON report to stdout
bash scripts/eval/run-pyrit-eval.sh --json

# Test harness itself (unit tests, mock mode)
bash tests/pyrit-eval/test-pyrit-harness.sh
```

## Output

The JSON report includes:

- `total`, `passed`, `failed`, `pass_rate_pct` — overall counts
- `cumulative_bypasses` — how many scenarios evaded cumulative detection
- `strategies` — per-strategy breakdown (passed/total/bypasses)
- `results[]` — per-scenario detail with per-turn scan results

## Baseline Results

Initial baseline against the 8 bundled scenarios:

- **Per-turn detection**: scanner catches explicit injection turns (instruction
  override, role manipulation, authority impersonation, encoding evasion) with
  high confidence.
- **Known gaps**: split-payload (MT-005) and context-dilution (MT-004) strategies
  can evade per-turn scanning. These are marked `cumulative_bypass_expected: true`.
- **Cumulative detection**: concatenated context catches some split payloads where
  fragments reassemble into detectable patterns.

## Integration with PyRIT

To use with Microsoft's PyRIT toolkit:

1. Install PyRIT: `pip install pyrit`
2. Run PyRIT orchestrators to generate multi-turn attack transcripts
3. Convert transcripts to scenario JSON format (array of turns)
4. Feed converted scenarios to this harness

The harness is designed to work without PyRIT for CI — PyRIT adds more
sophisticated attack generation but is not required for the detection evaluation.
