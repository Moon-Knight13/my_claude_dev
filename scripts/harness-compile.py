#!/usr/bin/env python3
"""Harness index compiler — Phase 0 validation build.

Reads harness/index.yaml and compiles mode definitions to harness-specific
output format. Currently supports target: claude.

Usage:
    python scripts/harness-compile.py claude --mode platform-ops [--dry-run] [--diff]
    python scripts/harness-compile.py validate --mode platform-ops
"""

import argparse
import difflib
import json
import os
import sys

import yaml


def load_index(repo_root):
    index_path = os.path.join(repo_root, "harness", "index.yaml")
    with open(index_path) as f:
        return yaml.safe_load(f)


def load_meta(repo_root, mode_dir):
    meta_path = os.path.join(repo_root, "harness", mode_dir, "meta.yaml")
    with open(meta_path) as f:
        return yaml.safe_load(f)


def read_file(path):
    with open(path) as f:
        return f.read()


def compile_settings_json(meta):
    """Convert meta.yaml to Claude Code settings.json format."""
    settings = {
        "_mode": meta["name"],
        "_description": meta["description"],
    }
    return json.dumps(settings, indent=2) + "\n"


def compile_claude_mode(repo_root, mode_name, mode_config):
    """Compile a mode to Claude Code output files.

    Returns dict mapping output path (relative to repo root) to content.
    """
    mode_dir = mode_config["dir"]
    harness_dir = os.path.join(repo_root, "harness", mode_dir)
    output_prefix = os.path.join(".claude", "modes", mode_name)

    outputs = {}

    prompt_path = os.path.join(harness_dir, "prompt.md")
    if os.path.exists(prompt_path):
        outputs[os.path.join(output_prefix, "system-prompt.md")] = read_file(prompt_path)

    tools_path = os.path.join(harness_dir, "tools.yaml")
    if os.path.exists(tools_path):
        outputs[os.path.join(output_prefix, "tool-policy.yaml")] = read_file(tools_path)

    meta_path = os.path.join(harness_dir, "meta.yaml")
    if os.path.exists(meta_path):
        meta = load_meta(repo_root, mode_dir)
        outputs[os.path.join(output_prefix, "settings.json")] = compile_settings_json(meta)

    return outputs


def show_diff(rel_path, expected, actual):
    """Print unified diff between expected (compiled) and actual (on-disk)."""
    expected_lines = expected.splitlines(keepends=True)
    actual_lines = actual.splitlines(keepends=True)
    diff = difflib.unified_diff(
        actual_lines, expected_lines,
        fromfile=f"current/{rel_path}",
        tofile=f"compiled/{rel_path}",
    )
    diff_text = "".join(diff)
    if diff_text:
        print(diff_text, end="")
        return True
    return False


def cmd_compile(args, repo_root):
    index = load_index(repo_root)
    mode_name = args.mode

    if mode_name not in index["modes"]:
        print(f"error: mode '{mode_name}' not in index", file=sys.stderr)
        return 1

    mode_config = index["modes"][mode_name]
    outputs = compile_claude_mode(repo_root, mode_name, mode_config)

    if not outputs:
        print("nothing to compile", file=sys.stderr)
        return 1

    has_diff = False
    for rel_path, content in sorted(outputs.items()):
        abs_path = os.path.join(repo_root, rel_path)

        if args.diff:
            if os.path.exists(abs_path):
                actual = read_file(abs_path)
                if show_diff(rel_path, content, actual):
                    has_diff = True
                else:
                    print(f"  identical: {rel_path}")
            else:
                print(f"  new file: {rel_path}")
                has_diff = True
        elif args.dry_run:
            print(f"  would write: {rel_path} ({len(content)} bytes)")
        else:
            os.makedirs(os.path.dirname(abs_path), exist_ok=True)
            with open(abs_path, "w") as f:
                f.write(content)
            print(f"  wrote: {rel_path}")

    if args.diff:
        return 1 if has_diff else 0
    return 0


def cmd_validate(args, repo_root):
    index = load_index(repo_root)
    mode_name = args.mode

    if mode_name not in index["modes"]:
        print(f"error: mode '{mode_name}' not in index", file=sys.stderr)
        return 1

    mode_config = index["modes"][mode_name]
    outputs = compile_claude_mode(repo_root, mode_name, mode_config)

    all_match = True
    for rel_path, expected in sorted(outputs.items()):
        abs_path = os.path.join(repo_root, rel_path)

        if not os.path.exists(abs_path):
            print(f"  MISSING: {rel_path}", file=sys.stderr)
            all_match = False
            continue

        actual = read_file(abs_path)
        if actual != expected:
            print(f"  MISMATCH: {rel_path}", file=sys.stderr)
            show_diff(rel_path, expected, actual)
            all_match = False
        else:
            print(f"  OK: {rel_path}")

    if all_match:
        print(f"\nvalidate: {mode_name} — all files match")
        return 0
    else:
        print(f"\nvalidate: {mode_name} — FAILED", file=sys.stderr)
        return 1


def find_repo_root():
    path = os.path.dirname(os.path.abspath(__file__))
    while path != "/":
        if os.path.isdir(os.path.join(path, "harness")):
            return path
        path = os.path.dirname(path)
    print("error: could not find repo root (no harness/ directory)", file=sys.stderr)
    sys.exit(1)


def main():
    parser = argparse.ArgumentParser(description="Harness index compiler")
    sub = parser.add_subparsers(dest="command")

    compile_p = sub.add_parser("claude", help="Compile to Claude Code format")
    compile_p.add_argument("--mode", required=True)
    compile_p.add_argument("--dry-run", action="store_true")
    compile_p.add_argument("--diff", action="store_true")

    validate_p = sub.add_parser("validate", help="Validate compiled output matches current files")
    validate_p.add_argument("--mode", required=True)

    args = parser.parse_args()
    if not args.command:
        parser.print_help()
        return 1

    repo_root = find_repo_root()

    if args.command == "claude":
        return cmd_compile(args, repo_root)
    elif args.command == "validate":
        return cmd_validate(args, repo_root)

    return 1


if __name__ == "__main__":
    sys.exit(main())
