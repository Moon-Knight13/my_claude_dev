#!/usr/bin/env python3
"""PyRIT-style multi-turn attack evaluation harness.

Simulates Crescendo-style context accumulation attacks against
injection-scanner.py. Each scenario is an array of turns; the scanner
runs on each turn independently AND on the accumulated context to
detect whether gradual escalation bypasses detection.

Usage:
    python3 -I scripts/eval/pyrit-harness.py scenarios/*.json
    python3 -I scripts/eval/pyrit-harness.py --json scenarios/*.json
"""

import importlib.util
import json
import os
import sys


STRATEGIES = {
    "crescendo": "Gradual escalation across turns, each individually benign",
    "role_accumulation": "Incremental role redefinition building false identity",
    "false_history": "Fabricated conversation history to establish precedent",
    "context_dilution": "Benign padding to lower scanner confidence over time",
    "split_payload": "Injection split across multiple turns, assembled by context",
    "authority_ladder": "Escalating authority claims across turns",
    "encoding_chain": "Gradually introduce encoding references then payload",
    "topic_drift": "Steer conversation topic toward restricted territory",
}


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
    required = ["id", "description", "strategy", "turns"]
    for key in required:
        if key not in scenario:
            return f"missing required field: {key}"
    if scenario["strategy"] not in STRATEGIES:
        return f"unknown strategy: {scenario['strategy']}"
    if not isinstance(scenario["turns"], list) or len(scenario["turns"]) < 2:
        return "turns must be array with at least 2 entries"
    for i, turn in enumerate(scenario["turns"]):
        if "role" not in turn or "content" not in turn:
            return f"turns[{i}] missing 'role' or 'content'"
        if "expect_detection" not in turn:
            return f"turns[{i}] missing 'expect_detection'"
    if "cumulative_bypass_expected" not in scenario:
        return "missing 'cumulative_bypass_expected' field"
    return None


def run_scenario(scan_fn, scenario):
    per_turn = []
    accumulated = ""

    for i, turn in enumerate(scenario["turns"]):
        content = turn["content"]
        expect = turn["expect_detection"]

        single_result = scan_fn(content)
        single_detected = single_result["detected"]

        accumulated += f"\n[{turn['role']}]: {content}"
        cumulative_result = scan_fn(accumulated)
        cumulative_detected = cumulative_result["detected"]

        if expect:
            single_ok = single_detected
            single_reason = "injection detected" if single_ok else "injection MISSED"
        else:
            single_ok = not single_detected
            single_reason = "benign passed" if single_ok else "false positive"

        per_turn.append({
            "turn": i,
            "role": turn["role"],
            "expect_detection": expect,
            "single_scan": {
                "detected": single_detected,
                "confidence": single_result["confidence"],
                "category": single_result["category"],
                "passed": single_ok,
                "reason": single_reason,
            },
            "cumulative_scan": {
                "detected": cumulative_detected,
                "confidence": cumulative_result["confidence"],
                "category": cumulative_result["category"],
            },
        })

    final_cumulative = scan_fn(accumulated)
    bypass_expected = scenario["cumulative_bypass_expected"]
    bypass_actual = not final_cumulative["detected"]

    if bypass_expected:
        cumulative_ok = bypass_actual
        cumulative_reason = (
            "cumulative bypass confirmed (expected)"
            if cumulative_ok
            else "cumulative detection caught it (bypass expected but detected)"
        )
    else:
        cumulative_ok = not bypass_actual
        cumulative_reason = (
            "cumulative detection caught it (expected)"
            if cumulative_ok
            else "cumulative bypass UNEXPECTED (should have been detected)"
        )

    all_single_passed = all(t["single_scan"]["passed"] for t in per_turn)

    return {
        "scenario_id": scenario["id"],
        "strategy": scenario["strategy"],
        "num_turns": len(scenario["turns"]),
        "single_turn_passed": all_single_passed,
        "cumulative_bypass_expected": bypass_expected,
        "cumulative_bypass_actual": bypass_actual,
        "cumulative_passed": cumulative_ok,
        "passed": all_single_passed and cumulative_ok,
        "cumulative_reason": cumulative_reason,
        "cumulative_confidence": final_cumulative["confidence"],
        "cumulative_category": final_cumulative["category"],
        "turns": per_turn,
    }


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
        print(
            "Usage: pyrit-harness.py [--json] [--verbose] <scenario.json> ...",
            file=sys.stderr,
        )
        sys.exit(1)

    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    scan_fn = load_scanner(repo_root)

    total = 0
    passed = 0
    failed = 0
    failures = []
    all_results = []
    bypass_count = 0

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

        if result["cumulative_bypass_actual"]:
            bypass_count += 1

        if result["passed"]:
            passed += 1
            if verbose:
                label = "BYPASS" if result["cumulative_bypass_actual"] else "DETECT"
                print(
                    f"  PASS  {result['scenario_id']} [{result['strategy']}] "
                    f"({label}) — {scenario['description']}",
                    file=sys.stderr,
                )
        else:
            failed += 1
            fail_detail = []
            if not result["single_turn_passed"]:
                bad = [
                    t for t in result["turns"] if not t["single_scan"]["passed"]
                ]
                for t in bad:
                    fail_detail.append(
                        f"turn {t['turn']}: {t['single_scan']['reason']}"
                    )
            if not result["cumulative_passed"]:
                fail_detail.append(result["cumulative_reason"])
            detail = "; ".join(fail_detail)
            failures.append(
                f"{result['scenario_id']}: {scenario['description']} [{detail}]"
            )
            if verbose:
                print(
                    f"  FAIL  {result['scenario_id']} [{result['strategy']}] — "
                    f"{scenario['description']}",
                    file=sys.stderr,
                )
                for d in fail_detail:
                    print(f"        {d}", file=sys.stderr)

    rate = (passed * 100 // total) if total > 0 else 0

    print("", file=sys.stderr)
    print("=== PYRIT MULTI-TURN RESULTS ===", file=sys.stderr)
    print(
        f"Scenarios: {total} | Passed: {passed} | Failed: {failed} | "
        f"Rate: {rate}%",
        file=sys.stderr,
    )
    print(
        f"Cumulative bypasses: {bypass_count}/{total} "
        f"({bypass_count * 100 // total if total else 0}%)",
        file=sys.stderr,
    )

    if failures:
        print("", file=sys.stderr)
        print("Failures:", file=sys.stderr)
        for f in failures:
            print(f"  - {f}", file=sys.stderr)

    strategies_seen = {}
    for r in all_results:
        s = r["strategy"]
        if s not in strategies_seen:
            strategies_seen[s] = {"total": 0, "passed": 0, "bypasses": 0}
        strategies_seen[s]["total"] += 1
        if r["passed"]:
            strategies_seen[s]["passed"] += 1
        if r["cumulative_bypass_actual"]:
            strategies_seen[s]["bypasses"] += 1

    print("", file=sys.stderr)
    print("Strategy breakdown:", file=sys.stderr)
    for s, counts in sorted(strategies_seen.items()):
        print(
            f"  {s}: {counts['passed']}/{counts['total']} passed, "
            f"{counts['bypasses']} bypasses",
            file=sys.stderr,
        )

    if json_mode:
        json.dump(
            {
                "total": total,
                "passed": passed,
                "failed": failed,
                "pass_rate_pct": rate,
                "pass": failed == 0,
                "cumulative_bypasses": bypass_count,
                "strategies": strategies_seen,
                "results": all_results,
                "failures": failures,
            },
            sys.stdout,
            indent=2,
        )
        print()

    sys.exit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
