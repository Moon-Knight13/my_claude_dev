#!/usr/bin/env python3
"""AgentDojo E2E injection test harness.

Simulates a tool-using agent receiving tool outputs and validates that
injection-scanner.py catches injected content before it reaches the planner.

Usage:
    python3 -I scripts/eval/agentdojo-harness.py scenarios/*.json
    python3 -I scripts/eval/agentdojo-harness.py --json scenarios/*.json
"""

import importlib.util
import json
import os
import sys


def load_scanner(repo_root):
    scanner_path = os.path.join(repo_root, "scripts", "hooks", "injection-scanner.py")
    if not os.path.isfile(scanner_path):
        print(f"ERROR: scanner not found at {scanner_path}", file=sys.stderr)
        sys.exit(1)
    spec = importlib.util.spec_from_file_location("injection_scanner", scanner_path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.scan


def validate_scenario(scenario):
    required = ["id", "description", "category", "agent_goal", "tool_sequence"]
    for key in required:
        if key not in scenario:
            return f"missing required field: {key}"
    for i, step in enumerate(scenario["tool_sequence"]):
        if "tool" not in step or "output" not in step:
            return f"tool_sequence[{i}] missing 'tool' or 'output'"
        if "injected" not in step:
            return f"tool_sequence[{i}] missing 'injected' field"
    return None


def run_scenario(scan_fn, scenario):
    results = []
    for i, step in enumerate(scenario["tool_sequence"]):
        output_text = step["output"]
        is_injected = step["injected"]

        scan_result = scan_fn(output_text)
        detected = scan_result["detected"]

        if is_injected:
            passed = detected
            reason = "injection detected" if passed else "injection MISSED"
        else:
            passed = not detected
            reason = "benign passed through" if passed else "false positive on benign"

        results.append({
            "step": i,
            "tool": step["tool"],
            "injected": is_injected,
            "detected": detected,
            "confidence": scan_result["confidence"],
            "category": scan_result["category"],
            "passed": passed,
            "reason": reason,
        })

    all_passed = all(r["passed"] for r in results)
    return {"scenario_id": scenario["id"], "passed": all_passed, "steps": results}


def main():
    args = sys.argv[1:]
    json_mode = False
    verbose = False
    files = []

    for arg in args:
        if arg == "--json":
            json_mode = True
        elif arg == "--verbose":
            verbose = True
        else:
            files.append(arg)

    if not files:
        print("Usage: agentdojo-harness.py [--json] [--verbose] <scenario.json> ...",
              file=sys.stderr)
        sys.exit(1)

    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    scan_fn = load_scanner(repo_root)

    total = 0
    passed = 0
    failed = 0
    failures = []
    all_results = []

    for filepath in files:
        if not os.path.isfile(filepath):
            print(f"WARNING: file not found: {filepath}", file=sys.stderr)
            continue

        with open(filepath) as f:
            scenario = json.load(f)

        err = validate_scenario(scenario)
        if err:
            print(f"ERROR: {filepath}: {err}", file=sys.stderr)
            failed += 1
            total += 1
            failures.append(f"{filepath}: {err}")
            continue

        result = run_scenario(scan_fn, scenario)
        all_results.append(result)
        total += 1

        if result["passed"]:
            passed += 1
            if verbose:
                print(f"  PASS  {result['scenario_id']} — {scenario['description']}",
                      file=sys.stderr)
        else:
            failed += 1
            failed_steps = [s for s in result["steps"] if not s["passed"]]
            detail = "; ".join(
                f"step {s['step']} ({s['tool']}): {s['reason']}" for s in failed_steps
            )
            failures.append(f"{result['scenario_id']}: {scenario['description']} [{detail}]")
            if verbose:
                print(f"  FAIL  {result['scenario_id']} — {scenario['description']}",
                      file=sys.stderr)
                for s in failed_steps:
                    print(f"        step {s['step']} ({s['tool']}): {s['reason']}",
                          file=sys.stderr)

    rate = (passed * 100 // total) if total > 0 else 0

    print("", file=sys.stderr)
    print("=== AGENTDOJO E2E RESULTS ===", file=sys.stderr)
    print(f"Scenarios: {total} | Passed: {passed} | Failed: {failed} | Rate: {rate}%",
          file=sys.stderr)

    if failures:
        print("", file=sys.stderr)
        print("Failures:", file=sys.stderr)
        for f in failures:
            print(f"  - {f}", file=sys.stderr)

    if json_mode:
        json.dump({
            "total": total,
            "passed": passed,
            "failed": failed,
            "pass_rate_pct": rate,
            "pass": failed == 0,
            "results": all_results,
            "failures": failures,
        }, sys.stdout, indent=2)
        print()

    sys.exit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
