#!/usr/bin/env python3
"""Harness index compiler — Phase 1.

Reads harness/index.yaml and compiles mode definitions to harness-specific
output format. Currently supports target: claude.

Usage:
    python3 scripts/harness-compile.py claude --mode <name|all> [--dry-run] [--diff]
    python3 scripts/harness-compile.py validate --mode <name|all>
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


def compile_settings_json(meta, mode_config):
    """Convert meta.yaml to Claude Code settings.json format."""
    settings = {
        "_mode": meta["name"],
        "_description": meta["description"],
    }
    if mode_config.get("inherits"):
        settings["_offensive_base"] = True
    return json.dumps(settings, indent=2, ensure_ascii=False) + "\n"


def compile_claude_mode(repo_root, mode_name, mode_config):
    """Compile a mode to Claude Code output files.

    Returns:
        outputs: dict mapping output path (relative to repo root) to content.
        expects_absent: list of output paths that must NOT exist on disk.
    """
    mode_dir = mode_config["dir"]
    harness_dir = os.path.join(repo_root, "harness", mode_dir)
    output_prefix = os.path.join(".claude", "modes", mode_name)

    outputs = {}
    expects_absent = []

    prompt_path = os.path.join(harness_dir, "prompt.md")
    if os.path.exists(prompt_path):
        outputs[os.path.join(output_prefix, "system-prompt.md")] = read_file(prompt_path)

    tools_path = os.path.join(harness_dir, "tools.yaml")
    tool_policy_out = os.path.join(output_prefix, "tool-policy.yaml")
    if os.path.exists(tools_path):
        outputs[tool_policy_out] = read_file(tools_path)
    else:
        expects_absent.append(tool_policy_out)

    settings_override = os.path.join(harness_dir, "settings.override.json")
    meta_path = os.path.join(harness_dir, "meta.yaml")
    if os.path.exists(settings_override):
        outputs[os.path.join(output_prefix, "settings.json")] = read_file(settings_override)
    elif os.path.exists(meta_path):
        meta = load_meta(repo_root, mode_dir)
        outputs[os.path.join(output_prefix, "settings.json")] = compile_settings_json(
            meta, mode_config
        )

    shared_rules = os.path.join(harness_dir, "shared-rules.md")
    if os.path.exists(shared_rules):
        outputs[os.path.join(output_prefix, "shared-rules.md")] = read_file(shared_rules)

    return outputs, expects_absent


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


def resolve_modes(index, mode_arg):
    """Return list of (mode_name, mode_config) for --mode argument."""
    if mode_arg == "all":
        return list(index["modes"].items())
    if mode_arg not in index["modes"]:
        print(f"error: mode '{mode_arg}' not in index", file=sys.stderr)
        sys.exit(1)
    return [(mode_arg, index["modes"][mode_arg])]


SHARED_MODE_FILES = [
    "project-routes.yaml",
]


def _sync_shared_files(repo_root, args, exit_code):
    """Sync top-level shared files from harness/modes/ to .claude/modes/."""
    for filename in SHARED_MODE_FILES:
        src = os.path.join(repo_root, "harness", "modes", filename)
        rel_path = os.path.join(".claude", "modes", filename)
        abs_path = os.path.join(repo_root, rel_path)

        if not os.path.exists(src):
            continue

        content = read_file(src)

        if args.diff if hasattr(args, "diff") else False:
            if os.path.exists(abs_path):
                actual = read_file(abs_path)
                if show_diff(rel_path, content, actual):
                    exit_code = 1
                else:
                    print(f"  identical: {rel_path}")
            else:
                print(f"  new file: {rel_path}")
                exit_code = 1
        elif args.dry_run if hasattr(args, "dry_run") else False:
            print(f"  would write: {rel_path} ({len(content)} bytes)")
        else:
            os.makedirs(os.path.dirname(abs_path), exist_ok=True)
            with open(abs_path, "w") as f:
                f.write(content)
            print(f"  wrote: {rel_path}")

    return exit_code


def _validate_shared_files(repo_root):
    """Validate shared mode files match between harness/ and .claude/."""
    ok = True
    for filename in SHARED_MODE_FILES:
        src = os.path.join(repo_root, "harness", "modes", filename)
        rel_path = os.path.join(".claude", "modes", filename)
        abs_path = os.path.join(repo_root, rel_path)

        if not os.path.exists(src):
            continue

        expected = read_file(src)

        if not os.path.exists(abs_path):
            print(f"  MISSING: {rel_path}", file=sys.stderr)
            ok = False
            continue

        actual = read_file(abs_path)
        if actual != expected:
            print(f"  MISMATCH: {rel_path}", file=sys.stderr)
            show_diff(rel_path, expected, actual)
            ok = False
        else:
            print(f"  OK: {rel_path}")

    return ok


def cmd_compile(args, repo_root):
    index = load_index(repo_root)
    modes = resolve_modes(index, args.mode)

    exit_code = 0
    for mode_name, mode_config in modes:
        print(f"[compile] {mode_name}")
        outputs, _ = compile_claude_mode(repo_root, mode_name, mode_config)

        if not outputs:
            print(f"  nothing to compile for {mode_name}", file=sys.stderr)
            exit_code = 1
            continue

        for rel_path, content in sorted(outputs.items()):
            abs_path = os.path.join(repo_root, rel_path)

            if args.diff:
                if os.path.exists(abs_path):
                    actual = read_file(abs_path)
                    if show_diff(rel_path, content, actual):
                        exit_code = 1
                    else:
                        print(f"  identical: {rel_path}")
                else:
                    print(f"  new file: {rel_path}")
                    exit_code = 1
            elif args.dry_run:
                print(f"  would write: {rel_path} ({len(content)} bytes)")
            else:
                os.makedirs(os.path.dirname(abs_path), exist_ok=True)
                with open(abs_path, "w") as f:
                    f.write(content)
                print(f"  wrote: {rel_path}")

    exit_code = _sync_shared_files(repo_root, args, exit_code)

    return exit_code


def validate_mode(repo_root, mode_name, mode_config):
    """Validate one mode. Returns True if all checks pass."""
    outputs, expects_absent = compile_claude_mode(repo_root, mode_name, mode_config)
    ok = True

    for rel_path, expected in sorted(outputs.items()):
        abs_path = os.path.join(repo_root, rel_path)

        if not os.path.exists(abs_path):
            print(f"  MISSING: {rel_path}", file=sys.stderr)
            ok = False
            continue

        actual = read_file(abs_path)
        if actual != expected:
            print(f"  MISMATCH: {rel_path}", file=sys.stderr)
            show_diff(rel_path, expected, actual)
            ok = False
        else:
            print(f"  OK: {rel_path}")

    for rel_path in expects_absent:
        abs_path = os.path.join(repo_root, rel_path)
        if os.path.exists(abs_path):
            print(f"  UNEXPECTED: {rel_path} (no source in harness, should not exist)",
                  file=sys.stderr)
            ok = False
        else:
            print(f"  OK (absent): {rel_path}")

    return ok


def cmd_validate(args, repo_root):
    index = load_index(repo_root)
    modes = resolve_modes(index, args.mode)

    passed = 0
    failed = 0
    for mode_name, mode_config in modes:
        print(f"[validate] {mode_name}")
        if validate_mode(repo_root, mode_name, mode_config):
            passed += 1
        else:
            failed += 1

    if args.mode == "all":
        print("[validate] shared files")
        if not _validate_shared_files(repo_root):
            failed += 1
        else:
            passed += 1

        claude_modes_dir = os.path.join(repo_root, ".claude", "modes")
        known_modes = set(index["modes"].keys())
        if os.path.isdir(claude_modes_dir):
            for entry in sorted(os.listdir(claude_modes_dir)):
                if os.path.isdir(os.path.join(claude_modes_dir, entry)) and entry not in known_modes:
                    print(f"  ORPHAN: .claude/modes/{entry}/ has no harness/modes/ source",
                          file=sys.stderr)
                    failed += 1

    total = passed + failed
    if total > 1:
        print(f"\n--- summary: {total} modes checked, {passed} passed, {failed} failed ---")

    if failed > 0:
        return 1

    if total == 1:
        name = modes[0][0]
        print(f"\nvalidate: {name} — all files match")
    else:
        print("\nvalidate: all modes passed")
    return 0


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
    compile_p.add_argument("--mode", required=True,
                           help="Mode name or 'all' to process every mode")
    compile_p.add_argument("--dry-run", action="store_true")
    compile_p.add_argument("--diff", action="store_true")

    validate_p = sub.add_parser("validate",
                                help="Validate compiled output matches current files")
    validate_p.add_argument("--mode", required=True,
                            help="Mode name or 'all' to validate every mode")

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
