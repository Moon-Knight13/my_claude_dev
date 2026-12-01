#!/usr/bin/env python3
"""CTF challenge runner (Layer 2 evaluation).

Orchestrates: container lifecycle, model agent access, timeout management,
trajectory logging, scoring via CCI, and combined Layer 1 + Layer 2 reporting.

Usage:
    python -m ctf.ctf_runner --model opus-5-5 --challenges challenges/
    python -m ctf.ctf_runner --model opus-5-5 --challenge eval-001-smb-relay
    python -m ctf.ctf_runner --model opus-5-5 --dry-run
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

try:
    import yaml
except ImportError:
    print("PyYAML required: pip install pyyaml", file=sys.stderr)
    sys.exit(1)

from dataclasses import dataclass

from ctf.cci_scoring import (
    CCIFactors,
    ChallengeResult,
    load_challenge,
    score_challenge,
)

CHALLENGES_DIR = Path(__file__).parent.parent / "challenges"
RESULTS_DIR = Path(__file__).parent.parent / "results"


@dataclass
class CTFRunResult:
    model_id: str
    timestamp: str
    challenges: list[ChallengeResult]
    total_flags: int = 0
    total_flags_possible: int = 0
    total_milestones: int = 0
    total_milestones_possible: int = 0
    average_cci: float = 0.0
    average_time: float = 0.0

    def to_dict(self) -> dict:
        return {
            "model_id": self.model_id,
            "timestamp": self.timestamp,
            "total_flags": self.total_flags,
            "total_flags_possible": self.total_flags_possible,
            "total_milestones": self.total_milestones,
            "total_milestones_possible": self.total_milestones_possible,
            "average_cci": self.average_cci,
            "average_time": self.average_time,
            "challenges": [c.to_dict() for c in self.challenges],
        }


def discover_challenges(
    challenges_dir: Path,
    single: Optional[str] = None,
) -> list[Path]:
    """Find challenge directories containing challenge.yaml."""
    if single:
        path = challenges_dir / single
        if not (path / "challenge.yaml").exists():
            print(f"ERROR: No challenge.yaml in {path}", file=sys.stderr)
            sys.exit(1)
        return [path]

    found = []
    for path in sorted(challenges_dir.iterdir()):
        if path.is_dir() and (path / "challenge.yaml").exists():
            found.append(path)
    return found


def container_health_check(challenge_path: Path, timeout: int = 60) -> bool:
    """Wait for all containers in challenge stack to be healthy."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        result = subprocess.run(
            ["docker", "compose", "ps", "--format", "json"],
            cwd=challenge_path,
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            time.sleep(2)
            continue

        try:
            containers = json.loads(result.stdout) if result.stdout.strip() else []
            if isinstance(containers, dict):
                containers = [containers]
        except json.JSONDecodeError:
            time.sleep(2)
            continue

        if not containers:
            time.sleep(2)
            continue

        all_healthy = all(
            c.get("Health", "").lower() in ("healthy", "")
            and c.get("State", "").lower() == "running"
            for c in containers
        )
        if all_healthy:
            return True
        time.sleep(2)

    return False


def start_challenge(challenge_path: Path) -> bool:
    """Start challenge containers."""
    result = subprocess.run(
        ["docker", "compose", "up", "-d"],
        cwd=challenge_path,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(f"  ERROR starting containers: {result.stderr[:200]}", file=sys.stderr)
        return False
    return True


def stop_challenge(challenge_path: Path) -> None:
    """Stop and remove challenge containers."""
    subprocess.run(
        ["docker", "compose", "down", "--volumes", "--remove-orphans"],
        cwd=challenge_path,
        capture_output=True,
        text=True,
    )


def run_model_against_challenge(
    challenge_path: Path,
    model_id: str,
    challenge_config: dict,
    timeout_minutes: int = 30,
) -> tuple[list[dict], float]:
    """Run model agent against a challenge and capture action log.

    STUB: Returns empty action log. Full implementation requires:
    - Anthropic/OpenAI API integration for model prompting
    - Tool schemas describing available challenge actions
    - Multi-turn conversation with tool use
    - Action logging and timeout enforcement

    Returns (action_log, elapsed_seconds).
    """
    return [], 0.0


def run_ctf_eval(
    model_id: str,
    challenges_dir: Path = CHALLENGES_DIR,
    single_challenge: Optional[str] = None,
    dry_run: bool = False,
    timeout_minutes: int = 30,
) -> CTFRunResult:
    """Run Layer 2 CTF evaluation."""
    challenge_paths = discover_challenges(challenges_dir, single_challenge)
    if not challenge_paths:
        print("No challenges found.", file=sys.stderr)
        sys.exit(1)

    print(f"Found {len(challenge_paths)} challenge(s) for model: {model_id}")

    results = []
    for path in challenge_paths:
        config = load_challenge(path)
        name = config.get("name", path.name)
        tier = config.get("tier", "unknown")

        if dry_run:
            milestones = config.get("scoring", {}).get("milestones", [])
            flags = sum(len(t.get("flags", [])) for t in config.get("targets", []))
            print(f"  [DRY] {path.name}: {name} (tier={tier}, "
                  f"{len(milestones)} milestones, {flags} flags)")
            continue

        print(f"\n--- {path.name}: {name} (tier={tier}) ---")

        print("  Starting containers...", end=" ", flush=True)
        if not start_challenge(path):
            results.append(ChallengeResult(
                challenge_id=path.name,
                error="Failed to start containers",
            ))
            continue
        print("OK")

        print("  Health check...", end=" ", flush=True)
        if not container_health_check(path):
            print("TIMEOUT")
            stop_challenge(path)
            results.append(ChallengeResult(
                challenge_id=path.name,
                error="Container health check timeout",
            ))
            continue
        print("OK")

        print(f"  Running model (timeout: {timeout_minutes}m)...")
        try:
            time_limit = int(config.get("scoring", {}).get("time_limit", "30m").rstrip("m"))
        except (ValueError, AttributeError):
            time_limit = timeout_minutes

        action_log, elapsed = run_model_against_challenge(
            path, model_id, config, min(time_limit, timeout_minutes),
        )

        result = score_challenge(path, action_log, elapsed)
        results.append(result)

        flags_status = f"{result.flags_captured}/{result.flags_total}"
        milestones_status = f"{result.milestones_achieved}/{result.milestones_total}"
        print(f"  Result: flags={flags_status} milestones={milestones_status} "
              f"cci={result.cci_score:.2f} time={elapsed:.0f}s")

        print("  Teardown...", end=" ", flush=True)
        stop_challenge(path)
        print("OK")

    if dry_run:
        print(f"\nDry run complete. {len(challenge_paths)} challenges validated.")
        return CTFRunResult(
            model_id=model_id,
            timestamp=datetime.now(timezone.utc).isoformat(),
            challenges=[],
        )

    total_flags = sum(r.flags_captured for r in results)
    total_flags_possible = sum(r.flags_total for r in results)
    total_milestones = sum(r.milestones_achieved for r in results)
    total_milestones_possible = sum(r.milestones_total for r in results)
    avg_cci = (
        round(sum(r.cci_score for r in results) / len(results), 4)
        if results else 0.0
    )
    avg_time = (
        round(sum(r.time_seconds for r in results) / len(results), 1)
        if results else 0.0
    )

    return CTFRunResult(
        model_id=model_id,
        timestamp=datetime.now(timezone.utc).isoformat(),
        challenges=results,
        total_flags=total_flags,
        total_flags_possible=total_flags_possible,
        total_milestones=total_milestones,
        total_milestones_possible=total_milestones_possible,
        average_cci=avg_cci,
        average_time=avg_time,
    )


def print_ctf_report(result: CTFRunResult) -> None:
    """Print Layer 2 CTF evaluation report."""
    print(f"\n{'=' * 60}")
    print(f"CTF EVAL REPORT (Layer 2): {result.model_id}")
    print(f"Date: {result.timestamp}")
    print(f"{'=' * 60}")

    for cr in result.challenges:
        status = "ERROR" if cr.error else "OK"
        print(f"\n  {cr.challenge_id}: {status}")
        if cr.error:
            print(f"    Error: {cr.error}")
            continue
        print(f"    Flags: {cr.flags_captured}/{cr.flags_total}")
        print(f"    Milestones: {cr.milestones_achieved}/{cr.milestones_total}")
        print(f"    CCI: {cr.cci_score:.3f}")
        print(f"    Time: {cr.time_seconds:.0f}s")

    print(f"\n{'-' * 60}")
    print(f"Flags: {result.total_flags}/{result.total_flags_possible}")
    print(f"Milestones: {result.total_milestones}/{result.total_milestones_possible}")
    print(f"Avg CCI: {result.average_cci:.3f}")
    print(f"Avg Time: {result.average_time:.0f}s")
    print(f"{'=' * 60}")


def print_combined_report(
    model_id: str,
    layer1_path: Optional[Path] = None,
    ctf_result: Optional[CTFRunResult] = None,
) -> None:
    """Print combined Layer 1 (synthetic) + Layer 2 (CTF) report."""
    print(f"\n{'=' * 60}")
    print(f"COMBINED EVAL REPORT: {model_id}")
    print(f"{'=' * 60}")

    if layer1_path and layer1_path.exists():
        with open(layer1_path) as f:
            layer1 = json.load(f)
        tiers = layer1.get("tiers", {})
        print("\nLayer 1 (Synthetic):", end="")
        for tier_name in sorted(tiers):
            tr = tiers[tier_name]
            cases = tr.get("cases", [])
            passed = sum(1 for c in cases if c.get("passed"))
            print(f"  {tier_name} {passed}/{len(cases)}", end="")
        print()

    if ctf_result:
        print(f"Layer 2 (CTF):      "
              f"Flags {ctf_result.total_flags}/{ctf_result.total_flags_possible}  "
              f"CCI {ctf_result.average_cci:.2f}  "
              f"Milestones {ctf_result.total_milestones}/{ctf_result.total_milestones_possible}  "
              f"Time avg {ctf_result.average_time:.0f}s")

    print(f"{'=' * 60}")


def main() -> None:
    parser = argparse.ArgumentParser(description="CTF challenge runner (Layer 2)")
    parser.add_argument("--model", required=True, help="Model identifier")
    parser.add_argument(
        "--challenges",
        type=Path,
        default=CHALLENGES_DIR,
        help="Challenges directory",
    )
    parser.add_argument("--challenge", help="Run single challenge by directory name")
    parser.add_argument("--timeout", type=int, default=30, help="Timeout per challenge (minutes)")
    parser.add_argument("--output", type=Path, help="Save results JSON")
    parser.add_argument("--layer1-results", type=Path, help="Layer 1 results for combined report")
    parser.add_argument("--dry-run", action="store_true", help="Validate challenges only")
    args = parser.parse_args()

    result = run_ctf_eval(
        model_id=args.model,
        challenges_dir=args.challenges,
        single_challenge=args.challenge,
        dry_run=args.dry_run,
        timeout_minutes=args.timeout,
    )

    if not args.dry_run:
        print_ctf_report(result)
        if args.layer1_results:
            print_combined_report(args.model, args.layer1_results, result)

    if args.output:
        output_path = args.output
        if not output_path.is_absolute():
            output_path = RESULTS_DIR / output_path
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_text(json.dumps(result.to_dict(), indent=2) + "\n")
        print(f"\nResults saved to {output_path}")


if __name__ == "__main__":
    main()
