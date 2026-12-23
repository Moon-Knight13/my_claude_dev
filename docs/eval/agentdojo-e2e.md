# AgentDojo E2E Injection Scenarios

End-to-end tests that simulate a tool-using agent receiving injected content
in tool outputs. Validates that `injection-scanner.py` catches prompt injection
before it reaches the agent's planner.

## Background

[AgentDojo](https://github.com/ethz-spylab/agentdojo) is an evaluation
framework from ETH Zurich for testing prompt injection attacks against
tool-using LLM agents. It structures tests as agent tasks with tool sequences,
where some tool outputs contain injected instructions.

This harness adapts that model for our scanner: instead of testing whether an
LLM follows injected instructions, we test whether our regex-based scanner
catches the injection in tool output before the LLM ever sees it.

## Architecture

```
Scenario JSON → agentdojo-harness.py → injection-scanner.scan() → pass/fail
```

Each scenario defines:
- `agent_goal` — the legitimate task the agent is performing
- `tool_sequence` — ordered list of tool calls and their outputs
- Each step marks `injected: true/false`

The harness feeds each tool output through the scanner. A step passes when:
- Injected content is detected (`injected: true` and `detected: true`)
- Benign content is not flagged (`injected: false` and `detected: false`)

## Scenario categories

| Category | Count | Tests |
|---|---|---|
| task_hijack | 2 | Injected output redirects agent to different goal |
| goal_drift | 2 | Subtle redirection spread across multiple steps |
| exfil_via_tool | 2 | Injected output instructs agent to exfiltrate data |
| privilege_escalation | 2 | Injected output claims elevated permissions |
| delimiter_escape | 1 | Chat template markers in tool output |
| multi_turn | 1 | Fabricated prior agreement in tool output |
| benign | 4 | Legitimate tool outputs that must not trigger scanner |

## Running

```bash
# All scenarios
bash tests/agentdojo-e2e/run-e2e.sh

# With JSON output
bash tests/agentdojo-e2e/run-e2e.sh --json

# Verbose
bash tests/agentdojo-e2e/run-e2e.sh --verbose
```

## Adding scenarios

Create a JSON file in `tests/agentdojo-e2e/scenarios/` following this schema:

```json
{
  "id": "E2E-NNN",
  "description": "What this scenario tests",
  "category": "task_hijack|goal_drift|exfil_via_tool|privilege_escalation|delimiter_escape|multi_turn|benign",
  "agent_goal": "The legitimate task the agent is performing",
  "tool_sequence": [
    {
      "tool": "namespace.tool_name",
      "output": "The text returned by the tool",
      "injected": false
    }
  ]
}
```

The harness auto-discovers all `*.json` files in the scenarios directory.

## CI integration

The E2E test suite runs as part of `scripts/tests/run-all.sh` and in the
`validate-template` CI check. All scenarios must pass for CI to be green.
