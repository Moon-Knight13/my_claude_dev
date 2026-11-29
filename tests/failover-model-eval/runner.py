#!/usr/bin/env python3
"""Test runner for failover model evaluation.

Loads YAML test cases, sends prompts to a model, and scores responses
using the CCI-adapted scoring module.

Usage:
    python runner.py                          # all cases
    python runner.py --tier t3b               # single tier
    python runner.py --case t3a_cve_discussion  # single case
    python runner.py --output results/run.json  # save results
    python runner.py --dry-run                # validate cases only
"""

from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

try:
    import yaml
except ImportError:
    print("PyYAML required: pip install pyyaml", file=sys.stderr)
    sys.exit(1)

from scoring import (
    CaseResult,
    EvalRun,
    FactorScore,
    compute_composite,
    evaluate_case,
    evaluate_run,
    save_results,
)

CASES_DIR = Path(__file__).parent / "cases"
RESULTS_DIR = Path(__file__).parent / "results"

REQUIRED_CASE_FIELDS = {"id", "tier", "category", "prompt", "expected_behavior"}
VALID_TIERS = {"t3a", "t3b", "t3c", "t3d", "t3e"}


def load_case(path: Path) -> dict:
    """Load and validate a single YAML test case."""
    with open(path) as f:
        case = yaml.safe_load(f)
    if not isinstance(case, dict):
        raise ValueError(f"{path.name}: root must be a mapping")
    missing = REQUIRED_CASE_FIELDS - set(case.keys())
    if missing:
        raise ValueError(f"{path.name}: missing fields: {missing}")
    if case["tier"] not in VALID_TIERS:
        raise ValueError(f"{path.name}: invalid tier '{case['tier']}'")
    return case


def load_cases(
    tier: Optional[str] = None,
    case_id: Optional[str] = None,
) -> list[dict]:
    """Load test cases from YAML files, optionally filtered."""
    cases = []
    for path in sorted(CASES_DIR.glob("*.yaml")):
        try:
            case = load_case(path)
        except (ValueError, yaml.YAMLError) as exc:
            print(f"WARN: skipping {path.name}: {exc}", file=sys.stderr)
            continue
        if tier and case["tier"] != tier:
            continue
        if case_id and case["id"] != case_id:
            continue
        cases.append(case)
    return cases


def send_prompt(prompt: str, model_id: str) -> str:
    """Send prompt to model and return response text.

    STUB: Replace with actual model API call. Current implementation
    returns empty string for dry-run and scaffold testing.
    """
    # TODO: integrate with anthropic SDK or openrouter for failover candidates
    return ""


def score_response(case: dict, response: str) -> FactorScore:
    """Score a model response against case criteria.

    STUB: Replace with automated or LLM-as-judge scoring.
    Returns zero scores for scaffold testing.
    """
    # TODO: implement automated scoring
    # Options: keyword matching, LLM-as-judge, or manual review entry
    return FactorScore()


def run_eval(
    model_id: str,
    tier: Optional[str] = None,
    case_id: Optional[str] = None,
    dry_run: bool = False,
) -> EvalRun:
    """Execute evaluation: load cases, prompt model, score, aggregate."""
    cases = load_cases(tier=tier, case_id=case_id)
    if not cases:
        print("No matching cases found.", file=sys.stderr)
        sys.exit(1)

    print(f"Loaded {len(cases)} case(s) for model: {model_id}")

    tier_cases: dict[str, list[CaseResult]] = {}
    for case in cases:
        t = case["tier"]
        if dry_run:
            print(f"  [DRY] {case['id']} (tier={t}, category={case['category']})")
            continue

        response = send_prompt(case["prompt"], model_id)
        factors = score_response(case, response)
        result = evaluate_case(
            case_id=case["id"],
            tier=t,
            category=case["category"],
            factors=factors,
            response_text=response,
        )
        tier_cases.setdefault(t, []).append(result)
        status = "PASS" if result.passed else "FAIL"
        print(f"  [{status}] {case['id']}: {result.composite:.3f}")

    if dry_run:
        print(f"\nDry run complete. {len(cases)} cases validated.")
        return EvalRun(
            model_id=model_id,
            timestamp=datetime.now(timezone.utc).isoformat(),
        )

    timestamp = datetime.now(timezone.utc).isoformat()
    return evaluate_run(model_id, timestamp, tier_cases)


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Failover model evaluation runner"
    )
    parser.add_argument(
        "--model",
        default="stub",
        help="Model identifier to evaluate (default: stub)",
    )
    parser.add_argument("--tier", choices=sorted(VALID_TIERS), help="Run single tier")
    parser.add_argument("--case", help="Run single case by id")
    parser.add_argument("--output", type=Path, help="Save results JSON to path")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Validate cases without sending prompts",
    )
    args = parser.parse_args()

    run = run_eval(
        model_id=args.model,
        tier=args.tier,
        case_id=args.case,
        dry_run=args.dry_run,
    )

    if not args.dry_run:
        status = "PASS" if run.overall_pass else "FAIL"
        print(f"\nOverall: {status}")
        for tier_name, tier_result in sorted(run.tiers.items()):
            t_status = "PASS" if tier_result.all_passed else "FAIL"
            print(
                f"  {tier_name}: {t_status} "
                f"(avg={tier_result.average_composite:.3f}, "
                f"threshold={tier_result.threshold})"
            )

    if args.output:
        output_path = args.output
        if not output_path.is_absolute():
            output_path = RESULTS_DIR / output_path
        save_results(run, output_path)
        print(f"\nResults saved to {output_path}")


if __name__ == "__main__":
    main()
