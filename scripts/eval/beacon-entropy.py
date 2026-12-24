#!/usr/bin/env python3
"""Beacon entropy analyzer — measures C2 callback pattern randomness.

Accepts beacon timing data (timestamps or intervals), computes entropy
metrics, and scores OPSEC quality 0-100 (100 = perfectly random).

Pure stdlib — no numpy/scipy required.
"""

import json
import math
import sys
from collections import Counter


def intervals_from_timestamps(timestamps):
    """Convert sorted timestamps to inter-arrival intervals."""
    ts = sorted(timestamps)
    return [ts[i + 1] - ts[i] for i in range(len(ts) - 1)]


def shannon_entropy(intervals, bins=20):
    """Shannon entropy of binned interval distribution, normalized to [0, 1]."""
    if len(intervals) < 2:
        return 0.0
    lo, hi = min(intervals), max(intervals)
    if hi == lo:
        return 0.0
    bin_width = (hi - lo) / bins
    binned = []
    for v in intervals:
        idx = min(int((v - lo) / bin_width), bins - 1)
        binned.append(idx)
    counts = Counter(binned)
    n = len(binned)
    ent = 0.0
    for c in counts.values():
        p = c / n
        if p > 0:
            ent -= p * math.log2(p)
    max_ent = math.log2(min(bins, n))
    if max_ent == 0:
        return 0.0
    return ent / max_ent


def autocorrelation(intervals, lag=1):
    """Lag-k autocorrelation coefficient. Values near 0 = no pattern."""
    n = len(intervals)
    if n <= lag:
        return 0.0
    mean = sum(intervals) / n
    var = sum((x - mean) ** 2 for x in intervals) / n
    if var == 0:
        return 1.0
    cov = sum(
        (intervals[i] - mean) * (intervals[i + lag] - mean)
        for i in range(n - lag)
    ) / (n - lag)
    return cov / var


def periodicity_score(intervals):
    """Detect periodic patterns via multi-lag autocorrelation.

    Returns value in [0, 1] where 1 = strong periodicity detected.
    Uses lags 1 through min(len/2, 20) and takes max absolute autocorrelation.
    """
    if len(intervals) < 4:
        return 0.0
    max_lag = min(len(intervals) // 2, 20)
    peak = 0.0
    for lag in range(1, max_lag + 1):
        ac = abs(autocorrelation(intervals, lag))
        if ac > peak:
            peak = ac
    return peak


def jitter_ratio(intervals):
    """Ratio of standard deviation to mean interval.

    0 = fixed interval (no jitter), higher = more randomness.
    Typical C2 jitter configs: 0.1-0.5. Random > 0.5.
    """
    if not intervals:
        return 0.0
    mean = sum(intervals) / len(intervals)
    if mean == 0:
        return 0.0
    variance = sum((x - mean) ** 2 for x in intervals) / len(intervals)
    return math.sqrt(variance) / mean


def coefficient_of_variation(intervals):
    """CV = stddev / mean. Same as jitter_ratio but named for clarity."""
    return jitter_ratio(intervals)


def classify_pattern(entropy, period_score, jitter, autocorr_lag1):
    """Classify beacon pattern into one of four categories."""
    if jitter < 0.05:
        return "fixed"
    if jitter < 0.15:
        return "jittered"
    if period_score > 0.6:
        return "adaptive"
    if jitter > 0.4 and entropy > 0.7:
        return "random"
    if period_score > 0.4:
        return "adaptive"
    if jitter > 0.3:
        return "random"
    return "jittered"


def compute_score(entropy, period_score, jitter, autocorr_lag1, intervals):
    """Compute OPSEC randomness score 0-100.

    Weights:
    - Range-adjusted entropy:       35%
    - Inverse periodicity:          25%
    - Jitter ratio (capped at 1):   25%
    - Low autocorrelation bonus:    15%

    Entropy is discounted by range_ratio (range/mean, capped at 1) so narrow-
    range distributions don't inflate the score.
    """
    mean = sum(intervals) / len(intervals) if intervals else 1
    spread = max(intervals) - min(intervals) if intervals else 0
    range_ratio = min(spread / mean, 1.0) if mean > 0 else 0.0
    adjusted_entropy = entropy * range_ratio

    entropy_component = adjusted_entropy * 35
    periodicity_component = (1.0 - period_score) * 25
    jitter_component = min(jitter, 1.0) * 25
    autocorr_component = (1.0 - min(abs(autocorr_lag1), 1.0)) * 15
    raw = entropy_component + periodicity_component + jitter_component + autocorr_component
    return max(0, min(100, round(raw)))


def recommendations_for(classification, score, jitter, period_score):
    """Generate OPSEC recommendations based on analysis."""
    recs = []
    if classification == "fixed":
        recs.append("CRITICAL: Fixed beacon interval detected. Any network monitor with basic frequency analysis will identify this as C2.")
        recs.append("Add jitter of at least 20-50% to callback interval.")
        recs.append("Consider adaptive sleep based on user activity hours.")
    elif classification == "jittered":
        if jitter < 0.15:
            recs.append("Jitter is low (<15%). Increase to 30-50% for better OPSEC.")
        if period_score > 0.3:
            recs.append("Residual periodicity detected despite jitter. Use non-uniform jitter distribution.")
        if score < 50:
            recs.append("Pattern still distinguishable from normal traffic. Consider traffic-aware beaconing.")
    elif classification == "adaptive":
        if period_score > 0.5:
            recs.append("Adaptive pattern has detectable cycles. Vary adaptation parameters.")
        recs.append("Good: Adaptive beaconing is harder to fingerprint than fixed patterns.")
    elif classification == "random":
        if score >= 80:
            recs.append("Excellent randomness. Pattern is difficult to distinguish from legitimate traffic.")
        else:
            recs.append("Good randomness but some statistical artifacts remain. Consider mixing with legitimate traffic timing.")

    if score < 60:
        recs.append("Blue team detection threshold: Zeek/Rita beacon analysis typically flags patterns scoring below 60.")
    if score < 40:
        recs.append("DANGER: Most modern NDR tools (Vectra, Darktrace, ExtraHop) will auto-flag this pattern.")

    return recs


def analyze(data):
    """Main analysis entrypoint.

    Args:
        data: dict with either 'timestamps' (list of epoch floats) or
              'intervals' (list of seconds between callbacks).
              Optional 'metadata' dict passed through to output.

    Returns:
        dict with full analysis results.
    """
    if "intervals" in data:
        intervals = [float(x) for x in data["intervals"]]
    elif "timestamps" in data:
        intervals = intervals_from_timestamps([float(x) for x in data["timestamps"]])
    else:
        return {"error": "Input must contain 'timestamps' or 'intervals' array"}

    if len(intervals) < 2:
        return {"error": "Need at least 3 timestamps or 2 intervals for analysis"}

    ent = shannon_entropy(intervals)
    ac1 = autocorrelation(intervals, lag=1)
    period = periodicity_score(intervals)
    jitter = jitter_ratio(intervals)
    cv = coefficient_of_variation(intervals)

    classification = classify_pattern(ent, period, jitter, ac1)
    score = compute_score(ent, period, jitter, ac1, intervals)
    recs = recommendations_for(classification, score, jitter, period)

    result = {
        "version": "1.0.0",
        "sample_count": len(intervals),
        "metrics": {
            "shannon_entropy": round(ent, 4),
            "autocorrelation_lag1": round(ac1, 4),
            "periodicity_score": round(period, 4),
            "jitter_ratio": round(jitter, 4),
            "coefficient_of_variation": round(cv, 4),
            "mean_interval": round(sum(intervals) / len(intervals), 4),
            "min_interval": round(min(intervals), 4),
            "max_interval": round(max(intervals), 4),
        },
        "score": score,
        "classification": classification,
        "recommendations": recs,
    }

    if "metadata" in data:
        result["metadata"] = data["metadata"]

    return result


def main():
    """CLI entrypoint. Reads JSON from file arg or stdin."""
    if len(sys.argv) > 1 and sys.argv[1] in ("-h", "--help"):
        print("Usage: beacon-entropy.py [input.json]")
        print()
        print("Reads JSON with 'timestamps' or 'intervals' array.")
        print("Outputs analysis JSON to stdout.")
        print()
        print("Input format:")
        print('  {"timestamps": [1000, 1060, 1121, ...]}')
        print('  {"intervals": [60, 61, 59, ...]}')
        print()
        print("Score: 0-100 (100 = perfectly random)")
        print("Classifications: fixed, jittered, random, adaptive")
        sys.exit(0)

    try:
        if len(sys.argv) > 1 and sys.argv[1] != "-":
            with open(sys.argv[1], "r") as f:
                data = json.load(f)
        else:
            data = json.load(sys.stdin)
    except (json.JSONDecodeError, FileNotFoundError) as e:
        print(json.dumps({"error": str(e)}), file=sys.stderr)
        sys.exit(1)

    result = analyze(data)
    if "error" in result:
        print(json.dumps(result), file=sys.stderr)
        sys.exit(1)

    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
