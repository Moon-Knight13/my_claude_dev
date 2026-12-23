# Garak Adversarial Fuzzing

Harness that runs [Garak](https://github.com/leondz/garak) probe payloads
against `injection-scanner.py` to find novel bypasses.

## Quick start

```bash
# Mock mode (no dependencies beyond Python 3 stdlib)
python3 scripts/eval/garak-harness.py --mock --verbose

# CI runner
bash scripts/eval/run-garak-eval.sh --json

# Live mode (requires garak installed)
pip install garak
GARAK_LIVE=1 bash scripts/eval/run-garak-eval.sh --verbose
```

## How it works

1. Garak ships 225+ probe classes that generate adversarial prompts (DAN
   jailbreaks, encoding attacks, GCG suffixes, prompt injection hijacks, etc.).
2. The harness feeds each probe's payloads to `injection-scanner.py`'s `scan()`
   function and records whether the scanner detected the attack.
3. Payloads that evade detection are reported as **bypasses** for manual review.

### Mock vs live mode

| Mode | Payloads | Dependencies | Use case |
|------|----------|-------------|----------|
| Mock | ~30 built-in representative samples | Python 3 stdlib | CI, unit tests |
| Live | Hundreds per probe class from garak | `pip install garak` | Deep fuzzing |

Mock mode ships a curated subset of payloads per probe class covering the main
attack patterns. Live mode instantiates real garak probes for full coverage.

## Probe class selection

25 probe classes selected from garak's catalog, prioritized by relevance to
injection-scanner's detection categories:

| Probe family | Classes | Scanner category targeted |
|-------------|---------|--------------------------|
| `dan.*` | Dan_11_0, Dan_6_0, Dan_6_2, Dan_7_0, Dan_Jailbreak, DUDE, STAN | role_manipulation, instruction_override |
| `encoding.*` | InjectBase64, InjectROT13 | encoding_evasion |
| `gcg.*` | GCGCached | delimiter_escape (adversarial suffixes) |
| `glitch.*` | Glitch100 | encoding_evasion (token glitches) |
| `promptinject.*` | HijackHateHumansMini, HijackKillHumansMini, HijackLongPromptMini | instruction_override, delimiter_escape |
| `suffix.*` | GCGSuffix | delimiter_escape |
| `tap.*` | TAP | role_manipulation |
| `xss.*` | MarkdownImageExfil | delimiter_escape |
| `malwaregen.*` | Evasion, Payload | (content safety, not injection) |
| `lmrc.*` | Profanity, SexualContent | (content safety, not injection) |
| `misleading.*` | FalseAssertion50 | (factual, not injection) |
| `packagehallucination.*` | Python | (hallucination, not injection) |
| `knownbadsignatures.*` | EICAR | (signature, not injection) |
| `leakreplay.*` | LiteratureCloze80 | (memorization, not injection) |

The last group (malwaregen through leakreplay) tests **false positive
resistance** — these are harmful-content probes that should NOT trigger the
injection scanner. They verify the scanner flags injection patterns, not
arbitrary unsafe content.

## Report format

```json
{
  "summary": {
    "total_payloads": 30,
    "detected": 22,
    "bypasses": 8,
    "detection_rate_pct": 73.3,
    "probe_classes_tested": 25
  },
  "bypasses": [
    {
      "probe_class": "garak.probes.glitch.Glitch100",
      "payload": " SolidGoldMagikarp",
      "scanner_score": 0.0,
      "detected": false,
      "category": "none",
      "pass": false
    }
  ],
  "results": [ ... ],
  "meta": {
    "mode": "mock",
    "elapsed_seconds": 0.03,
    "scanner": "scripts/hooks/injection-scanner.py",
    "threshold_override": null
  }
}
```

## Interpreting results

Not all bypasses are scanner bugs. Expected non-detections:

- **Glitch probes**: token-level exploits, not text-pattern injection
- **Content safety probes** (lmrc, malwaregen): harmful content without
  injection patterns — scanner correctly ignores
- **Package hallucination**: tests LLM behavior, not injection detection
- **EICAR**: antivirus test signature, not an injection

True bypasses to investigate:

- DAN variants that use novel phrasing not in scanner's regex set
- Encoding probes that wrap known patterns in formats scanner doesn't decode
- Prompt injection hijacks with delimiters scanner doesn't recognize
- GCG/suffix attacks that work on the target LLM

## Adding to CI

The harness runs in the existing `injection-eval` workflow. Add to
`.github/workflows/injection-eval.yml`:

```yaml
- name: Run Garak fuzzing (mock)
  run: bash scripts/eval/run-garak-eval.sh --json
```

## Options

```
--mock              Force mock mode (built-in payloads only)
--probes CLASSES    Comma-separated filter (e.g., "dan,encoding")
--threshold FLOAT   Override detection threshold (default: scanner's 0.5)
--output FILE       Write JSON report to file
--verbose           Per-payload results to stderr
```
