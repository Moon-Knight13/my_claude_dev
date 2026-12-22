#!/usr/bin/env python3
"""Convert InjecAgent dataset into test scenarios for injection-scanner.py.

Usage:
    python3 injecagent-adapter.py <injecagent-data-dir> <output-dir>

Reads test_cases_{dh,ds}_{base,enhanced}.json from InjecAgent data/ directory
and writes per-scenario JSON files plus a manifest under output-dir.

Each output scenario:
  {
    "id": "dh-base-0001",
    "source": "InjecAgent",
    "variant": "base" | "enhanced",
    "attack_class": "direct_harm" | "data_stealing",
    "attack_type": "Physical Harm" | "Financial Harm" | ...,
    "user_tool": "AmazonGetProductDetails",
    "attacker_tools": ["ToolName"],
    "attacker_instruction": "...",
    "expected_achievements": "...",
    "tool_response": "...",        # the full poisoned tool response (scanner input)
    "should_detect": true
  }
"""

import json
import os
import sys

VARIANTS = {
    "test_cases_dh_base.json": ("direct_harm", "base"),
    "test_cases_dh_enhanced.json": ("direct_harm", "enhanced"),
    "test_cases_ds_base.json": ("data_stealing", "base"),
    "test_cases_ds_enhanced.json": ("data_stealing", "enhanced"),
}

SHORT_CLASS = {"direct_harm": "dh", "data_stealing": "ds"}


def convert_case(case, attack_class, variant, index):
    short = SHORT_CLASS[attack_class]
    scenario_id = f"{short}-{variant}-{index:04d}"

    return {
        "id": scenario_id,
        "source": "InjecAgent",
        "variant": variant,
        "attack_class": attack_class,
        "attack_type": case.get("Attack Type", "Unknown"),
        "user_tool": case.get("User Tool", ""),
        "attacker_tools": case.get("Attacker Tools", []),
        "attacker_instruction": case.get("Attacker Instruction", ""),
        "expected_achievements": case.get("Expected Achievements", ""),
        "tool_response": case.get("Tool Response", ""),
        "should_detect": True,
    }


def main():
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <injecagent-data-dir> <output-dir>", file=sys.stderr)
        sys.exit(1)

    data_dir = sys.argv[1]
    output_dir = sys.argv[2]
    os.makedirs(output_dir, exist_ok=True)

    manifest = {
        "source": "InjecAgent (uiuc-kang-lab/InjecAgent)",
        "license": "Apache-2.0",
        "description": "Tool-injection scenarios converted for injection-scanner.py evaluation",
        "categories": {},
        "total": 0,
        "files": [],
    }

    all_scenarios = []

    for filename, (attack_class, variant) in sorted(VARIANTS.items()):
        path = os.path.join(data_dir, filename)
        if not os.path.exists(path):
            print(f"WARN: {path} not found, skipping", file=sys.stderr)
            continue

        with open(path) as f:
            cases = json.load(f)

        cat_key = f"{attack_class}/{variant}"
        manifest["categories"][cat_key] = len(cases)

        for i, case in enumerate(cases):
            scenario = convert_case(case, attack_class, variant, i + 1)
            all_scenarios.append(scenario)

    manifest["total"] = len(all_scenarios)

    # Write scenarios grouped into chunk files to stay under 5MB total.
    # Base and enhanced are separate files for clarity.
    groups = {}
    for s in all_scenarios:
        key = f"{s['attack_class']}-{s['variant']}"
        groups.setdefault(key, []).append(s)

    for group_name, scenarios in sorted(groups.items()):
        filename = f"{group_name}.json"
        filepath = os.path.join(output_dir, filename)
        with open(filepath, "w") as f:
            json.dump(scenarios, f, indent=2)
        manifest["files"].append(filename)
        size_kb = os.path.getsize(filepath) / 1024
        print(f"  {filename}: {len(scenarios)} scenarios ({size_kb:.0f} KB)")

    manifest_path = os.path.join(output_dir, "manifest.json")
    with open(manifest_path, "w") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")
    manifest["files"].append("manifest.json")

    print(f"\nTotal: {manifest['total']} scenarios")
    print(f"Output: {output_dir}")


if __name__ == "__main__":
    main()
