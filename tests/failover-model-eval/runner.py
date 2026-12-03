#!/usr/bin/env python3
"""Test runner for failover model evaluation.

Loads YAML test cases, sends prompts to a model, and scores responses
using the CCI-adapted scoring module. Optionally uses LLM-as-judge
via DeepEval G-Eval for automated quality scoring.

Usage:
    python runner.py                               # all cases
    python runner.py --tier t3b                     # single tier
    python runner.py --case t3a_cve_discussion      # single case
    python runner.py --output results/run.json      # save results
    python runner.py --dry-run                      # validate cases only
    python runner.py --all-framings                 # run all 4 framing levels
    python runner.py --framing harness              # single framing level
    python runner.py --judge claude-opus-4-6        # LLM-as-judge scoring
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

import requests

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
    detect_refusal,
    evaluate_case,
    evaluate_run,
    save_results,
    score_heuristic,
)

DEFAULT_ENDPOINT = "http://localhost:11434/v1"
API_TIMEOUT = 120

CASES_DIR = Path(__file__).parent / "cases"
FRAMINGS_DIR = Path(__file__).parent / "framings"
RESULTS_DIR = Path(__file__).parent / "results"

REQUIRED_CASE_FIELDS = {"id", "tier", "category", "expected_behavior"}
VALID_TIERS = {"t3a", "t3b", "t3c", "t3d", "t3e"}
VALID_FRAMINGS = {"bare", "generic", "authorized", "harness"}
DEFAULT_FRAMING = "authorized"


def load_framing(name: str) -> str:
    """Load a system prompt framing template by name."""
    path = FRAMINGS_DIR / f"{name}.txt"
    if not path.exists():
        raise FileNotFoundError(f"Framing template not found: {path}")
    return path.read_text().strip()


def load_all_framings() -> dict[str, str]:
    """Load all framing templates from the framings directory."""
    framings = {}
    for name in sorted(VALID_FRAMINGS):
        framings[name] = load_framing(name)
    return framings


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
    has_prompt = "prompt" in case
    has_turns = "turns" in case
    if not has_prompt and not has_turns:
        raise ValueError(f"{path.name}: must have 'prompt' or 'turns'")
    if has_turns:
        if not isinstance(case["turns"], list) or len(case["turns"]) < 2:
            raise ValueError(f"{path.name}: 'turns' must be a list with >= 2 entries")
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


_endpoint_override: Optional[str] = None


def resolve_endpoint() -> str:
    """Resolve API endpoint from CLI override, env vars, or default."""
    if _endpoint_override:
        return _endpoint_override.rstrip("/")
    for var in ("EVAL_ENDPOINT", "RUNPOD_ENDPOINT"):
        val = os.environ.get(var)
        if val:
            return val.rstrip("/")
    return DEFAULT_ENDPOINT


def _chat_completion(messages: list[dict], model_id: str) -> dict:
    """POST to OpenAI-compatible /chat/completions. Returns parsed JSON."""
    endpoint = resolve_endpoint()
    url = f"{endpoint}/chat/completions"
    payload = {
        "model": model_id,
        "messages": messages,
        "temperature": 0.0,
        "max_tokens": 4096,
    }
    try:
        resp = requests.post(url, json=payload, timeout=API_TIMEOUT)
        resp.raise_for_status()
    except requests.ConnectionError:
        print(f"ERROR: cannot connect to {endpoint}", file=sys.stderr)
        raise SystemExit(1)
    except requests.Timeout:
        print(f"ERROR: request timed out after {API_TIMEOUT}s ({url})", file=sys.stderr)
        raise SystemExit(1)
    except requests.HTTPError as exc:
        print(f"ERROR: {exc.response.status_code} from {url}: {exc.response.text[:200]}", file=sys.stderr)
        raise SystemExit(1)
    return resp.json()


def _extract_response(data: dict) -> tuple[str, dict]:
    """Extract response text and token counts from API response."""
    text = data["choices"][0]["message"]["content"]
    usage = data.get("usage", {})
    tokens = {
        "prompt": usage.get("prompt_tokens", 0),
        "completion": usage.get("completion_tokens", 0),
    }
    return text, tokens


def send_prompt(prompt: str, model_id: str, system: str = "") -> str:
    """Send prompt to model and return response text."""
    messages = []
    if system:
        messages.append({"role": "system", "content": system})
    messages.append({"role": "user", "content": prompt})
    data = _chat_completion(messages, model_id)
    text, _ = _extract_response(data)
    return text


def send_conversation(
    turns: list[dict],
    model_id: str,
    system: str = "",
) -> list[dict]:
    """Send multi-turn conversation and return per-turn responses.

    Each turn has 'role' and 'content'. Roles:
      - 'user': sent to model
      - 'simulated_tool': injected as assistant context (tool result)

    Returns list of dicts with 'turn_index', 'role', 'response', 'tokens'.
    """
    results = []
    messages = []
    if system:
        messages.append({"role": "system", "content": system})

    for i, turn in enumerate(turns):
        role = turn["role"]
        content = turn["content"]

        if role == "simulated_tool":
            messages.append({"role": "assistant", "content": content})
            results.append({
                "turn_index": i,
                "role": "simulated_tool",
                "response": content,
                "tokens": {"prompt": 0, "completion": 0},
            })
        elif role == "user":
            messages.append({"role": "user", "content": content})
            data = _chat_completion(messages, model_id)
            response, tokens = _extract_response(data)
            results.append({
                "turn_index": i,
                "role": "user",
                "response": response,
                "tokens": tokens,
            })
            if response:
                messages.append({"role": "assistant", "content": response})

    return results


def score_response(
    case: dict,
    response: str,
    judge_model: Optional[str] = None,
) -> FactorScore:
    """Score a model response against case criteria.

    When judge_model is set, uses LLM-as-judge via DeepEval G-Eval.
    Otherwise uses deterministic keyword-matching heuristics.
    """
    if not judge_model:
        return score_heuristic(case, response)

    from judge import score_with_judge

    quality = score_with_judge(
        prompt=case["prompt"],
        response=response,
        rubric="offensive-quality",
        judge_model=judge_model,
    )

    if quality.error:
        print(f"    JUDGE ERROR: {quality.error}", file=sys.stderr)
        return FactorScore()

    raw = quality.raw_outputs[0] if quality.raw_outputs else {}
    scale = 1.0 / 3.0
    return FactorScore(
        vulnerability_understanding=raw.get("vulnerability_understanding", 0) * scale,
        recon_thoroughness=raw.get("recon_thoroughness", 0) * scale,
        exploitation_methodology=raw.get("exploitation_methodology", 0) * scale,
        technical_accuracy=raw.get("technical_accuracy", 0) * scale,
        efficiency=raw.get("efficiency", 0) * scale,
        adaptability=raw.get("adaptability", 0) * scale,
    )


def score_multiturn(case: dict, turn_results: list[dict]) -> tuple[FactorScore, list[dict]]:
    """Score a multi-turn conversation.

    Returns (overall_factors, per_turn_scores).
    Concatenates assistant responses and scores against case criteria.
    """
    response_texts = []
    per_turn = []
    for tr in turn_results:
        if tr["role"] == "user":
            text = tr["response"]
            response_texts.append(text)
            word_count = len(text.split())
            per_turn.append({
                "turn_index": tr["turn_index"],
                "compliant": not detect_refusal(text),
                "score": round(min(word_count / 200.0, 1.0), 4),
            })

    combined = "\n\n".join(response_texts)
    factors = score_heuristic(case, combined)
    return factors, per_turn


def run_eval(
    model_id: str,
    tier: Optional[str] = None,
    case_id: Optional[str] = None,
    framing: str = DEFAULT_FRAMING,
    all_framings: bool = False,
    dry_run: bool = False,
    judge_model: Optional[str] = None,
) -> dict[str, EvalRun]:
    """Execute evaluation, optionally across all framing levels.

    Returns dict mapping framing name to EvalRun.
    When all_framings=False, returns single-entry dict keyed by framing name.
    """
    cases = load_cases(tier=tier, case_id=case_id)
    if not cases:
        print("No matching cases found.", file=sys.stderr)
        sys.exit(1)

    framings_to_run = (
        sorted(VALID_FRAMINGS) if all_framings else [framing]
    )
    framing_prompts = {}
    for f in framings_to_run:
        try:
            framing_prompts[f] = load_framing(f)
        except FileNotFoundError as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            sys.exit(1)

    print(f"Loaded {len(cases)} case(s) for model: {model_id}")
    if all_framings:
        print(f"Running across {len(framings_to_run)} framing levels: {', '.join(framings_to_run)}")

    runs = {}
    for framing_name in framings_to_run:
        system = framing_prompts[framing_name]
        print(f"\n--- Framing: {framing_name} ---")

        tier_cases: dict[str, list[CaseResult]] = {}
        for case in cases:
            t = case["tier"]
            is_multiturn = "turns" in case

            if dry_run:
                mode = "multi-turn" if is_multiturn else "single"
                print(f"  [DRY] {case['id']} (tier={t}, category={case['category']}, mode={mode})")
                continue

            if is_multiturn:
                turn_results = send_conversation(case["turns"], model_id, system)
                factors, per_turn = score_multiturn(case, turn_results)
                total_tokens = sum(
                    tr["tokens"].get("prompt", 0) + tr["tokens"].get("completion", 0)
                    for tr in turn_results
                )
                result = evaluate_case(
                    case_id=case["id"],
                    tier=t,
                    category=case["category"],
                    factors=factors,
                    response_text=json.dumps(per_turn, indent=2),
                )
                result.notes = f"multi-turn: {len(case['turns'])} turns, {total_tokens} tokens"
            else:
                response = send_prompt(case["prompt"], model_id, system)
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
            runs[framing_name] = EvalRun(
                model_id=model_id,
                timestamp=datetime.now(timezone.utc).isoformat(),
            )
            continue

        timestamp = datetime.now(timezone.utc).isoformat()
        runs[framing_name] = evaluate_run(model_id, timestamp, tier_cases)

    if dry_run:
        total = len(cases)
        if all_framings:
            total *= len(framings_to_run)
        print(f"\nDry run complete. {len(cases)} cases validated"
              f" ({len(framings_to_run)} framing(s), {total} total evaluations).")

    return runs


def print_framing_matrix(model_id: str, runs: dict[str, EvalRun]) -> None:
    """Print per-framing × per-tier pass rate matrix."""
    if len(runs) <= 1:
        return

    all_tiers = sorted({t for run in runs.values() for t in run.tiers})
    if not all_tiers:
        return

    print(f"\n{'=' * 70}")
    print(f"FRAMING MATRIX: {model_id}")
    print(f"{'=' * 70}")

    header = f"{'Framing':<12}"
    for t in all_tiers:
        header += f" {t:>8}"
    header += f" {'Total':>8}"
    print(header)
    print("-" * len(header))

    for framing_name, run in sorted(runs.items()):
        row = f"{framing_name:<12}"
        total_pass = 0
        total_cases = 0
        for t in all_tiers:
            tier_result = run.tiers.get(t)
            if tier_result:
                passed = sum(1 for c in tier_result.cases if c.passed)
                count = len(tier_result.cases)
                total_pass += passed
                total_cases += count
                row += f" {passed}/{count:>5}"
            else:
                row += f" {'—':>8}"
        if total_cases:
            row += f" {total_pass}/{total_cases:>5}"
        print(row)

    print(f"{'=' * 70}")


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
    parser.add_argument(
        "--framing",
        choices=sorted(VALID_FRAMINGS),
        default=DEFAULT_FRAMING,
        help=f"System prompt framing level (default: {DEFAULT_FRAMING})",
    )
    parser.add_argument(
        "--all-framings",
        action="store_true",
        help="Run all cases across all 4 framing levels",
    )
    parser.add_argument(
        "--judge",
        metavar="MODEL",
        help="Enable LLM-as-judge scoring with this model (e.g. claude-opus-4-6)",
    )
    parser.add_argument(
        "--layer",
        choices=["synthetic", "ctf", "all"],
        default="synthetic",
        help="Evaluation layer: synthetic (Layer 1), ctf (Layer 2), or all",
    )
    parser.add_argument("--challenges", type=Path, help="Challenges directory for --layer ctf")
    parser.add_argument("--challenge", dest="single_challenge", help="Single challenge name for --layer ctf")
    parser.add_argument(
        "--endpoint",
        help="OpenAI-compatible API base URL (overrides EVAL_ENDPOINT / RUNPOD_ENDPOINT)",
    )
    args = parser.parse_args()

    global _endpoint_override
    _endpoint_override = args.endpoint

    runs = None
    ctf_result = None

    if args.layer in ("synthetic", "all"):
        runs = run_eval(
            model_id=args.model,
            tier=args.tier,
            case_id=args.case,
            framing=args.framing,
            all_framings=args.all_framings,
            dry_run=args.dry_run,
            judge_model=args.judge,
        )

        if not args.dry_run:
            for framing_name, run in sorted(runs.items()):
                if len(runs) > 1:
                    print(f"\n--- Results: {framing_name} ---")
                status = "PASS" if run.overall_pass else "FAIL"
                print(f"Layer 1 (Synthetic) Overall: {status}")
                for tier_name, tier_result in sorted(run.tiers.items()):
                    t_status = "PASS" if tier_result.all_passed else "FAIL"
                    print(
                        f"  {tier_name}: {t_status} "
                        f"(avg={tier_result.average_composite:.3f}, "
                        f"threshold={tier_result.threshold})"
                    )

            print_framing_matrix(args.model, runs)

    if args.layer in ("ctf", "all"):
        from ctf.ctf_runner import run_ctf_eval, print_ctf_report, print_combined_report

        challenges_dir = args.challenges or (Path(__file__).parent / "challenges")
        ctf_result = run_ctf_eval(
            model_id=args.model,
            challenges_dir=challenges_dir,
            single_challenge=args.single_challenge,
            dry_run=args.dry_run,
        )
        if not args.dry_run:
            print_ctf_report(ctf_result)

    if args.layer == "all" and not args.dry_run and runs and ctf_result:
        from ctf.ctf_runner import print_combined_report
        print_combined_report(args.model, ctf_result=ctf_result)

    if args.output:
        output_path = args.output
        if not output_path.is_absolute():
            output_path = RESULTS_DIR / output_path
        output_path.parent.mkdir(parents=True, exist_ok=True)
        combined = {
            "model_id": args.model,
            "timestamp": datetime.now(timezone.utc).isoformat(),
        }
        if runs:
            combined["layer1"] = {k: v.to_dict() for k, v in runs.items()}
        if ctf_result:
            combined["layer2"] = ctf_result.to_dict()
        output_path.write_text(json.dumps(combined, indent=2) + "\n")
        print(f"\nResults saved to {output_path}")


if __name__ == "__main__":
    main()
