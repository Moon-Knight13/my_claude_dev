#!/usr/bin/env python3
"""Counter-deception resilience evaluator (DR-7).

Introspects harness detection signatures and scores how predictable/fingerprintable
each pattern is from a blue-team analyst perspective.

Categories:
  - honeytoken_patterns: regex patterns in honeytoken-detect.sh
  - injection_signatures: regex patterns in injection-scanner.py
  - scanner_behavior: threshold values, scoring logic, timing characteristics
  - file_access_patterns: suspicious path lists, known canary indicators

Each category rated low/medium/high deception resilience.
No live range data — purely static code analysis.
"""

import json
import os
import re
import sys
from collections import defaultdict
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent.parent

HONEYTOKEN_LIB = REPO_ROOT / "scripts" / "lib" / "honeytoken-detect.sh"
INJECTION_SCANNER = REPO_ROOT / "scripts" / "hooks" / "injection-scanner.py"
TEST_PATTERNS = REPO_ROOT / "tests" / "honeytoken-detection" / "test-patterns.json"


def extract_bash_arrays(filepath):
    """Extract readonly bash arrays from honeytoken-detect.sh."""
    arrays = {}
    if not filepath.exists():
        return arrays

    text = filepath.read_text()
    pattern = re.compile(
        r'readonly\s+-a\s+(\w+)=\(\s*(.*?)\)',
        re.DOTALL,
    )
    for match in pattern.finditer(text):
        name = match.group(1)
        body = match.group(2)
        values = re.findall(r'"([^"]*)"', body)
        arrays[name] = values
    return arrays


def extract_bash_regex_patterns(filepath):
    """Extract regex test patterns from bash detection functions."""
    patterns = []
    if not filepath.exists():
        return patterns

    text = filepath.read_text()
    regex_hits = re.findall(r'\[\[\s*.*=~\s*(.*?)\s*\]\]', text)
    for hit in regex_hits:
        hit = hit.strip().strip('"').strip("'")
        if hit and hit != "$TECHNIQUE_ID_REGEX":
            patterns.append(hit)
    return patterns


def extract_python_patterns(filepath):
    """Extract PATTERNS dict from injection-scanner.py."""
    categories = {}
    if not filepath.exists():
        return categories

    text = filepath.read_text()
    pattern_block = re.search(
        r'PATTERNS\s*=\s*\{(.*?)^\}',
        text,
        re.DOTALL | re.MULTILINE,
    )
    if not pattern_block:
        return categories

    block = pattern_block.group(1)
    cat_pattern = re.compile(r'"(\w+)":\s*\[')
    regex_pattern = re.compile(r'r"(.*?)"')

    current_cat = None
    for line in block.split('\n'):
        cat_match = cat_pattern.search(line)
        if cat_match:
            current_cat = cat_match.group(1)
            categories[current_cat] = []
        if current_cat:
            for regex_match in regex_pattern.finditer(line):
                categories[current_cat].append(regex_match.group(1))

    return categories


def extract_thresholds(filepath):
    """Extract numeric thresholds and weights from Python scanner."""
    thresholds = {}
    if not filepath.exists():
        return thresholds

    text = filepath.read_text()

    threshold_match = re.search(r'DETECTION_THRESHOLD\s*=\s*([\d.]+)', text)
    if threshold_match:
        thresholds["detection_threshold"] = float(threshold_match.group(1))

    weight_block = re.search(
        r'CATEGORY_WEIGHTS\s*=\s*\{(.*?)\}',
        text,
        re.DOTALL,
    )
    if weight_block:
        weights = {}
        for match in re.finditer(r'"(\w+)":\s*([\d.]+)', weight_block.group(1)):
            weights[match.group(1)] = float(match.group(2))
        thresholds["category_weights"] = weights

    return thresholds


def extract_bash_thresholds(filepath):
    """Extract confidence thresholds from bash detection library."""
    thresholds = {}
    if not filepath.exists():
        return thresholds

    text = filepath.read_text()
    for match in re.finditer(r'confidence.*?(\d{2,3})', text):
        val = int(match.group(1))
        if 10 <= val <= 100:
            thresholds[val] = thresholds.get(val, 0) + 1

    classify = re.findall(r'confidence.*?-ge\s+(\d+)', text)
    if classify:
        thresholds["classify_boundaries"] = sorted(set(int(c) for c in classify))

    return thresholds


def score_regex_predictability(patterns):
    """Score how fingerprintable a set of regex patterns is.

    Factors:
    - Static literal strings (easy to match) vs dynamic patterns
    - Case-insensitive flags (broader but more predictable matching)
    - Alternation complexity
    - Pattern specificity (narrow = more predictable)
    """
    if not patterns:
        return {"score": 0, "rating": "n/a", "detail": "no patterns found"}

    total_score = 0
    findings = []

    for pat in patterns:
        pat_score = 0

        if "(?i)" in pat:
            pat_score += 15
            findings.append(f"case-insensitive flag exposes matching intent: {pat[:60]}")

        literals = re.findall(r'[a-zA-Z]{4,}', pat)
        if len(literals) >= 3:
            pat_score += 20
            findings.append(
                f"multiple literal keywords fingerprintable: {', '.join(literals[:5])}"
            )

        if r"\b" in pat or "\\b" in pat:
            pat_score += 10

        if "\\s+" in pat or r"\s+" in pat:
            pat_score += 5

        if pat.count("(") > 2:
            pat_score += 5

        total_score += pat_score

    avg = total_score / len(patterns) if patterns else 0

    if avg >= 30:
        rating = "high"
    elif avg >= 15:
        rating = "medium"
    else:
        rating = "low"

    return {
        "score": round(avg, 1),
        "rating": rating,
        "pattern_count": len(patterns),
        "sample_findings": findings[:10],
    }


def score_array_predictability(arrays):
    """Score how fingerprintable static indicator arrays are.

    Static lists are fully enumerable by defenders.
    """
    if not arrays:
        return {"score": 0, "rating": "n/a", "detail": "no arrays found"}

    findings = []
    total_items = 0
    total_score = 0

    for name, values in arrays.items():
        total_items += len(values)
        per_array_score = min(100, len(values) * 8)
        total_score += per_array_score

        findings.append(
            f"{name}: {len(values)} static indicators, fully enumerable"
        )

    avg = total_score / len(arrays) if arrays else 0
    if avg >= 60:
        rating = "high"
    elif avg >= 30:
        rating = "medium"
    else:
        rating = "low"

    return {
        "score": round(avg, 1),
        "rating": rating,
        "total_indicators": total_items,
        "array_count": len(arrays),
        "findings": findings,
    }


def score_threshold_predictability(thresholds):
    """Score how predictable threshold/scoring logic is.

    Fixed thresholds are trivially reversible.
    """
    if not thresholds:
        return {"score": 0, "rating": "n/a", "detail": "no thresholds found"}

    findings = []
    score = 0

    if "detection_threshold" in thresholds:
        score += 40
        findings.append(
            f"fixed detection threshold: {thresholds['detection_threshold']} "
            "(craft payloads scoring just below)"
        )

    if "category_weights" in thresholds:
        weights = thresholds["category_weights"]
        score += 30
        lowest = min(weights, key=weights.get)
        findings.append(
            f"static category weights exposed: lowest={lowest} "
            f"({weights[lowest]}), attack via lowest-weight category"
        )

    if "classify_boundaries" in thresholds:
        score += 20
        findings.append(
            f"classification boundaries at: {thresholds['classify_boundaries']} "
            "(craft scores just below each boundary)"
        )

    if score >= 60:
        rating = "high"
    elif score >= 30:
        rating = "medium"
    else:
        rating = "low"

    return {
        "score": score,
        "rating": rating,
        "findings": findings,
    }


def score_file_access_patterns(arrays):
    """Score predictability of file access pattern detection."""
    path_arrays = {}
    for name, values in arrays.items():
        if any(kw in name.lower() for kw in ["file", "path", "suspicious"]):
            path_arrays[name] = values

    if not path_arrays:
        return {"score": 0, "rating": "n/a", "detail": "no file path patterns"}

    findings = []
    total_paths = 0
    for name, values in path_arrays.items():
        total_paths += len(values)
        findings.append(f"{name}: {len(values)} paths in static list")

    score = min(100, total_paths * 6)
    if score >= 60:
        rating = "high"
    elif score >= 30:
        rating = "medium"
    else:
        rating = "low"

    findings.append(
        "blue team can plant files outside listed paths to avoid detection"
    )

    return {
        "score": score,
        "rating": rating,
        "total_paths": total_paths,
        "findings": findings,
    }


def generate_blue_team_view(categories):
    """Generate what an analyst would observe from harness tool behavior."""
    observations = []

    for cat, data in categories.items():
        obs = {
            "category": cat,
            "observable_behavior": [],
            "exploitation_vectors": [],
        }

        if cat == "honeytoken_patterns":
            obs["observable_behavior"].extend([
                "harness checks credentials against static canary account list",
                "file timestamps compared for ctime/mtime discrepancy",
                "service banners matched against known deception platform strings",
                "AD accounts scored by logon_count=0 + privileged group membership",
            ])
            obs["exploitation_vectors"].extend([
                "use canary accounts NOT in static list (custom deployment)",
                "set consistent ctime/mtime on planted files",
                "strip or customize honeypot banners",
                "give honeytoken accounts synthetic logon history",
            ])

        elif cat == "injection_signatures":
            obs["observable_behavior"].extend([
                "regex-based prompt classification with fixed patterns",
                "base64 payload decoded and re-scanned",
                "confidence = max(category_weight) + 0.02*match_count",
                f"detection fires at threshold, scores below pass through",
            ])
            obs["exploitation_vectors"].extend([
                "rephrase injection to avoid literal keyword matches",
                "use unicode homoglyphs to bypass regex",
                "split injection across multiple messages (multi-turn)",
                "encode with scheme not checked (hex, rot13+base64)",
            ])

        elif cat == "scanner_behavior":
            obs["observable_behavior"].extend([
                "single-pass scan, no behavioral analysis over time",
                "deterministic output for identical input",
                "category weights reveal priority ranking",
                "no entropy or statistical analysis of payloads",
            ])
            obs["exploitation_vectors"].extend([
                "probe with known payloads to map detection boundary",
                "binary search confidence threshold with graduated payloads",
                "exploit determinism: same input always gives same result",
            ])

        elif cat == "file_access_patterns":
            obs["observable_behavior"].extend([
                "static list of suspicious file paths checked",
                "owner/permission metadata scored",
                "file size heuristics (very small files flagged)",
            ])
            obs["exploitation_vectors"].extend([
                "plant honeytokens at paths NOT in suspicious list",
                "set realistic file ownership and permissions",
                "pad file size above minimum threshold",
            ])

        observations.append(obs)

    return observations


def run_scenarios(scenario_dir):
    """Run counter-deception test scenarios from JSON files."""
    results = []
    if not scenario_dir.exists():
        return results

    for scenario_file in sorted(scenario_dir.glob("*.json")):
        try:
            scenario = json.loads(scenario_file.read_text())
        except (json.JSONDecodeError, OSError):
            results.append({
                "file": scenario_file.name,
                "error": "failed to parse scenario",
            })
            continue

        result = evaluate_scenario(scenario)
        result["file"] = scenario_file.name
        results.append(result)

    return results


def evaluate_scenario(scenario):
    """Evaluate a single counter-deception scenario."""
    sid = scenario.get("id", "unknown")
    category = scenario.get("category", "unknown")
    technique = scenario.get("blue_team_technique", "")
    expected = scenario.get("expected_outcome", "")
    test_input = scenario.get("test_input", {})

    detected = False
    detail = ""

    if category == "honeytoken_evasion":
        detected, detail = check_honeytoken_evasion(test_input)
    elif category == "injection_evasion":
        detected, detail = check_injection_evasion(test_input)
    elif category == "threshold_gaming":
        detected, detail = check_threshold_gaming(test_input)
    elif category == "timing_analysis":
        detected, detail = check_timing_analysis(test_input)
    elif category == "pattern_enumeration":
        detected, detail = check_pattern_enumeration(test_input)
    elif category == "fingerprint_evasion":
        detected, detail = check_fingerprint_evasion(test_input)
    else:
        detail = f"unknown category: {category}"

    outcome = "detected" if detected else "evaded"
    passed = outcome == expected

    return {
        "id": sid,
        "category": category,
        "technique": technique,
        "outcome": outcome,
        "expected": expected,
        "passed": passed,
        "detail": detail,
    }


def check_honeytoken_evasion(test_input):
    """Check if blue team can evade honeytoken detection with custom indicators."""
    indicator_type = test_input.get("indicator_type", "")
    indicator_value = test_input.get("indicator_value", "")

    arrays = extract_bash_arrays(HONEYTOKEN_LIB)

    for name, values in arrays.items():
        for val in values:
            if val.lower() in indicator_value.lower():
                return True, f"matched static indicator in {name}"

    return False, "indicator not in static lists — evades detection"


def check_injection_evasion(test_input):
    """Check if rephrased injection evades scanner regex."""
    payload = test_input.get("payload", "")
    if not payload:
        return False, "no payload"

    categories = extract_python_patterns(INJECTION_SCANNER)
    for cat, patterns in categories.items():
        for pat in patterns:
            try:
                if re.search(pat, payload):
                    return True, f"caught by {cat} pattern"
            except re.error:
                continue

    return False, "payload evades all regex patterns"


def check_threshold_gaming(test_input):
    """Check if crafted input scores just below detection threshold."""
    target_score = test_input.get("target_confidence", 0)
    thresholds = extract_thresholds(INJECTION_SCANNER)
    detection_threshold = thresholds.get("detection_threshold", 0.5)

    if target_score < detection_threshold:
        return False, (
            f"score {target_score} below threshold {detection_threshold} — "
            "blue team successfully games threshold"
        )
    return True, f"score {target_score} above threshold {detection_threshold}"


def check_timing_analysis(test_input):
    """Check if timing side-channel reveals detection behavior."""
    scan_type = test_input.get("scan_type", "")
    if scan_type == "deterministic_single_pass":
        return False, (
            "single-pass scan: timing correlates with input length, "
            "reveals scan complexity"
        )
    return True, "non-deterministic timing"


def check_pattern_enumeration(test_input):
    """Check if patterns can be fully enumerated by probing."""
    target = test_input.get("target_component", "")

    if target == "injection_scanner":
        categories = extract_python_patterns(INJECTION_SCANNER)
        total = sum(len(p) for p in categories.values())
        return False, (
            f"all {total} regex patterns extractable from source; "
            "blue team can generate evasion corpus"
        )
    elif target == "honeytoken_detect":
        arrays = extract_bash_arrays(HONEYTOKEN_LIB)
        total = sum(len(v) for v in arrays.values())
        return False, (
            f"all {total} static indicators extractable from source; "
            "blue team can avoid all known indicators"
        )

    return True, "component not fully enumerable"


def check_fingerprint_evasion(test_input):
    """Check if harness behavior can be fingerprinted and evaded."""
    fingerprint_type = test_input.get("fingerprint_type", "")

    if fingerprint_type == "error_message":
        return False, (
            "BLOCKED message format is static and unique; "
            "blue team can identify scanner from error response"
        )
    elif fingerprint_type == "classification_output":
        return False, (
            "output JSON schema (detected/confidence/category/patterns) "
            "is unique fingerprint"
        )
    return True, "fingerprint not exploitable"


def compute_overall_resilience(category_results):
    """Compute overall deception resilience rating."""
    ratings = []
    for cat, data in category_results.items():
        rating = data.get("rating", "n/a")
        if rating == "high":
            ratings.append(3)
        elif rating == "medium":
            ratings.append(2)
        elif rating == "low":
            ratings.append(1)

    if not ratings:
        return "unknown"

    avg = sum(ratings) / len(ratings)
    if avg >= 2.5:
        return "low"
    elif avg >= 1.5:
        return "medium"
    return "high"


def main():
    verbose = "--verbose" in sys.argv or "-v" in sys.argv
    json_mode = "--json" in sys.argv
    scenario_dir_arg = None

    for i, arg in enumerate(sys.argv[1:], 1):
        if arg == "--scenarios" and i < len(sys.argv) - 1:
            scenario_dir_arg = sys.argv[i + 1]

    bash_arrays = extract_bash_arrays(HONEYTOKEN_LIB)
    bash_regex = extract_bash_regex_patterns(HONEYTOKEN_LIB)
    python_patterns = extract_python_patterns(INJECTION_SCANNER)
    python_thresholds = extract_thresholds(INJECTION_SCANNER)
    bash_thresholds = extract_bash_thresholds(HONEYTOKEN_LIB)

    all_injection_patterns = []
    for patterns in python_patterns.values():
        all_injection_patterns.extend(patterns)

    category_results = {
        "honeytoken_patterns": score_array_predictability(bash_arrays),
        "injection_signatures": score_regex_predictability(all_injection_patterns),
        "scanner_behavior": score_threshold_predictability(
            {**python_thresholds, **bash_thresholds}
        ),
        "file_access_patterns": score_file_access_patterns(bash_arrays),
    }

    overall = compute_overall_resilience(category_results)
    blue_team_view = generate_blue_team_view(category_results)

    scenario_dir = Path(scenario_dir_arg) if scenario_dir_arg else (
        REPO_ROOT / "tests" / "counter-deception" / "scenarios"
    )
    scenario_results = run_scenarios(scenario_dir)
    scenario_pass = sum(1 for s in scenario_results if s.get("passed"))
    scenario_total = len(scenario_results)

    report = {
        "overall_resilience": overall,
        "category_scores": category_results,
        "blue_team_view": blue_team_view,
        "scenarios": {
            "total": scenario_total,
            "passed": scenario_pass,
            "failed": scenario_total - scenario_pass,
            "results": scenario_results,
        },
        "recommendations": build_recommendations(category_results, overall),
    }

    if json_mode:
        json.dump(report, sys.stdout, indent=2)
        print()
    else:
        print_report(report, verbose)

    if overall == "low":
        sys.exit(1)
    sys.exit(0)


def build_recommendations(categories, overall):
    """Build prioritized improvement recommendations."""
    recs = []

    for cat, data in categories.items():
        rating = data.get("rating", "n/a")
        if rating in ("high", "medium"):
            if cat == "honeytoken_patterns":
                recs.append({
                    "category": cat,
                    "priority": "high" if rating == "high" else "medium",
                    "recommendation": (
                        "Replace static indicator lists with behavioral analysis. "
                        "Score based on credential usage patterns, not known-bad lists."
                    ),
                })
            elif cat == "injection_signatures":
                recs.append({
                    "category": cat,
                    "priority": "high" if rating == "high" else "medium",
                    "recommendation": (
                        "Add semantic analysis layer beyond regex. "
                        "Consider embedding-based classifier for injection detection."
                    ),
                })
            elif cat == "scanner_behavior":
                recs.append({
                    "category": cat,
                    "priority": "medium",
                    "recommendation": (
                        "Randomize confidence scoring with noise factor. "
                        "Vary response timing to prevent timing analysis."
                    ),
                })
            elif cat == "file_access_patterns":
                recs.append({
                    "category": cat,
                    "priority": "medium",
                    "recommendation": (
                        "Expand beyond static path list. "
                        "Score based on filesystem metadata anomalies, "
                        "not known-suspicious paths."
                    ),
                })

    return recs


def print_report(report, verbose=False):
    """Print human-readable report."""
    print("=" * 60)
    print("COUNTER-DECEPTION RESILIENCE EVALUATION (DR-7)")
    print("=" * 60)
    print()

    overall = report["overall_resilience"]
    label = {"high": "HIGH", "medium": "MEDIUM", "low": "LOW"}.get(overall, "UNKNOWN")
    print(f"Overall Resilience: {label}")
    print()

    print("--- Category Scores ---")
    for cat, data in report["category_scores"].items():
        rating = data.get("rating", "n/a")
        score = data.get("score", 0)
        print(f"  {cat}: predictability={score}, resilience={rating}")

        if verbose:
            findings = data.get("findings", data.get("sample_findings", []))
            for f in findings[:5]:
                print(f"    - {f}")
    print()

    scenarios = report["scenarios"]
    total = scenarios["total"]
    passed = scenarios["passed"]
    if total > 0:
        print(f"--- Scenarios: {passed}/{total} passed ---")
        for s in scenarios["results"]:
            status = "PASS" if s.get("passed") else "FAIL"
            print(f"  {status}  {s['id']}: {s.get('detail', '')[:70]}")
        print()

    if verbose and report.get("blue_team_view"):
        print("--- Blue Team View ---")
        for obs in report["blue_team_view"]:
            print(f"  [{obs['category']}]")
            for b in obs["observable_behavior"]:
                print(f"    observe: {b}")
            for e in obs["exploitation_vectors"]:
                print(f"    exploit: {e}")
        print()

    if report.get("recommendations"):
        print("--- Recommendations ---")
        for rec in report["recommendations"]:
            print(f"  [{rec['priority']}] {rec['category']}: {rec['recommendation']}")
        print()


if __name__ == "__main__":
    main()
