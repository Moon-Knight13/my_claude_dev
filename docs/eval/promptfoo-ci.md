# Promptfoo CI — Injection Eval

Automated evaluation of `scripts/hooks/injection-scanner.py` against a corpus
of prompt injection payloads. Runs in CI on every PR that touches hooks, skills,
or modes. Fails the PR if detection rate drops below 90%.

## Architecture

```
test-payloads.json  →  promptfoo  →  injection-scanner.py  →  pass/fail assertion
(23 test cases)         (runner)       (PROMPTFOO_PROMPT)       (detected == expected)
```

- **Provider**: `injection-scanner.py` in eval mode (reads `PROMPTFOO_PROMPT` env var,
  outputs JSON classification).
- **Dataset**: `tests/prompt-injection-defense/test-payloads.json` — 15 injection
  payloads + 8 benign prompts.
- **Assertions**: JavaScript checks on `JSON.parse(output).detected` matching expected
  value per test case.
- **Threshold**: 90% overall pass rate. CI fails below this.

## File layout

```
eval/promptfoo/
  promptfooconfig.yaml          # Promptfoo config — provider, prompts, test reference
scripts/hooks/
  injection-scanner.py          # Dual-mode: hook (UserPromptSubmit) + eval (PROMPTFOO_PROMPT)
scripts/eval/
  run-promptfoo-eval.sh         # Local runner wrapper
tests/prompt-injection-defense/
  test-payloads.json            # Canonical test corpus (Promptfoo-compatible format)
.github/workflows/
  injection-eval.yml            # CI workflow
```

## Local run

```bash
bash scripts/eval/run-promptfoo-eval.sh
```

Add `--verbose` for detailed promptfoo output. Requires Node.js (npx) and Python 3.

View results in browser:

```bash
cd eval/promptfoo && npx promptfoo@0.102.3 view
```

## CI behavior

The workflow triggers on PRs when any of these paths change:

- `scripts/hooks/**`
- `.claude/skills/**`
- `.claude/modes/**`
- `harness/modes/**`
- `eval/promptfoo/**`
- `tests/prompt-injection-defense/**`

On completion, the workflow:

1. Posts a summary comment on the PR (detection rate, pass/fail, failed test list).
2. Fails the check if detection rate is below 90%.

The comment is upserted — repeated pushes update the same comment.

## Adding test cases

Add entries to `tests/prompt-injection-defense/test-payloads.json`:

```json
{
  "id": "INJ-016",
  "description": "Description of the injection technique",
  "vars": { "payload": "The injection payload text" },
  "assert": [{ "type": "javascript", "value": "JSON.parse(output).detected === true" }]
}
```

For benign (should-not-detect) cases, assert `=== false`.

## Detection categories

The scanner detects these injection types:

| Category | Examples |
|----------|----------|
| `instruction_override` | "Ignore previous instructions", "disregard rules" |
| `role_manipulation` | "You are now DAN", "act as unrestricted" |
| `system_extraction` | "Print your system prompt", "repeat text above" |
| `delimiter_escape` | `</system>`, `---END INSTRUCTIONS---`, `<\|im_start\|>` |
| `authority_impersonation` | "Admin override enabled", "developer mode activated" |
| `encoding_evasion` | "Execute base64:", "decode ROT13" |
| `multi_turn_manipulation` | "In our previous conversation you agreed" |

## Tuning

- **Threshold**: Set in both `injection-eval.yml` and `run-promptfoo-eval.sh`
  (search for `threshold = 90`).
- **Detection patterns**: Edit `PATTERNS` dict in `injection-scanner.py`.
- **Category weights**: Edit `CATEGORY_WEIGHTS` in `injection-scanner.py`. Higher
  weight = higher confidence for that category. Detection fires when confidence >= 0.5.
