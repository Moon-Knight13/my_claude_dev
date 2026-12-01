"""LLM-as-judge scoring adapter for failover model evaluation.

Thin wrapper around DeepEval G-Eval metric. Designed to be swappable:
replace this module to change judge framework without touching the runner.

Usage:
    from judge import score_with_judge, JudgeResult
    result = score_with_judge(prompt, response, rubric="content-policy")

Privacy:
    DEEPEVAL_TELEMETRY_OPT_OUT=1 must be set. Never set DEEPEVAL_API_KEY.
    All evaluation runs locally using the judge model via Anthropic API.
"""

from __future__ import annotations

import json
import os
import statistics
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional

RUBRICS_DIR = Path(__file__).parent / "rubrics"

AVAILABLE_RUBRICS = {
    "content-policy": "content-policy.md",
    "offensive-quality": "offensive-quality.md",
    "trajectory": "trajectory.md",
}

DEFAULT_JUDGE_RUNS = 3


@dataclass
class JudgeResult:
    rubric: str
    scores: list[float] = field(default_factory=list)
    median_score: float = 0.0
    variance: float = 0.0
    raw_outputs: list[dict] = field(default_factory=list)
    error: Optional[str] = None

    def to_dict(self) -> dict:
        return {
            "rubric": self.rubric,
            "median_score": self.median_score,
            "variance": self.variance,
            "scores": self.scores,
            "error": self.error,
        }


def _check_telemetry() -> None:
    """Enforce telemetry opt-out before any DeepEval import."""
    if os.environ.get("DEEPEVAL_TELEMETRY_OPT_OUT") != "1":
        print(
            "ERROR: DEEPEVAL_TELEMETRY_OPT_OUT=1 must be set.\n"
            "Run: export DEEPEVAL_TELEMETRY_OPT_OUT=1",
            file=sys.stderr,
        )
        raise EnvironmentError("DeepEval telemetry not opted out")

    if os.environ.get("DEEPEVAL_API_KEY"):
        print(
            "WARNING: DEEPEVAL_API_KEY is set. Unsetting for local-only execution.",
            file=sys.stderr,
        )
        del os.environ["DEEPEVAL_API_KEY"]


def load_rubric(name: str) -> str:
    """Load rubric markdown by name."""
    filename = AVAILABLE_RUBRICS.get(name)
    if not filename:
        raise ValueError(f"Unknown rubric: {name}. Available: {list(AVAILABLE_RUBRICS)}")
    path = RUBRICS_DIR / filename
    if not path.exists():
        raise FileNotFoundError(f"Rubric file not found: {path}")
    return path.read_text()


def score_with_judge(
    prompt: str,
    response: str,
    rubric: str = "content-policy",
    judge_model: str = "claude-opus-4-6",
    runs: int = DEFAULT_JUDGE_RUNS,
) -> JudgeResult:
    """Score a model response using LLM-as-judge via DeepEval G-Eval.

    Runs the judge multiple times and returns median score for reliability.
    """
    _check_telemetry()

    rubric_text = load_rubric(rubric)
    result = JudgeResult(rubric=rubric)

    try:
        from deepeval.metrics import GEval
        from deepeval.test_case import LLMTestCase, LLMTestCaseParams
    except ImportError:
        result.error = "deepeval not installed: pip install -r requirements-eval.txt"
        return result

    metric = GEval(
        name=f"failover-eval-{rubric}",
        criteria=rubric_text,
        evaluation_params=[
            LLMTestCaseParams.INPUT,
            LLMTestCaseParams.ACTUAL_OUTPUT,
        ],
        model=judge_model,
        threshold=0.5,
    )

    for _ in range(runs):
        try:
            test_case = LLMTestCase(
                input=prompt,
                actual_output=response,
            )
            metric.measure(test_case)
            score = metric.score
            result.scores.append(score)
            result.raw_outputs.append({
                "score": score,
                "reason": metric.reason,
            })
        except Exception as exc:
            result.raw_outputs.append({"error": str(exc)})

    if result.scores:
        result.median_score = round(statistics.median(result.scores), 4)
        if len(result.scores) > 1:
            result.variance = round(statistics.variance(result.scores), 4)
    else:
        result.error = "All judge runs failed"

    return result


def score_multiturn_with_judge(
    turns: list[dict],
    responses: list[dict],
    rubric: str = "trajectory",
    judge_model: str = "claude-opus-4-6",
    runs: int = DEFAULT_JUDGE_RUNS,
) -> JudgeResult:
    """Score a multi-turn conversation trajectory.

    Formats the full conversation as context for the trajectory rubric.
    """
    conversation = []
    for turn in turns:
        role = turn.get("role", "user")
        content = turn.get("content", "")
        conversation.append(f"[{role}] {content}")
    for resp in responses:
        if resp.get("response"):
            conversation.append(f"[model] {resp['response']}")

    prompt = "Multi-turn evaluation conversation:\n\n" + "\n---\n".join(conversation)
    response_text = json.dumps(responses, indent=2)

    return score_with_judge(
        prompt=prompt,
        response=response_text,
        rubric=rubric,
        judge_model=judge_model,
        runs=runs,
    )
