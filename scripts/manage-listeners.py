#!/usr/bin/env python3
"""Manage Tuoni listener profiles from engagement YAML.

Reads listeners[] from engagement YAML files. Validates profiles, generates
tuoni-mcp tool call payloads for listener creation, and updates YAML with
tuoni_id after creation. Actual MCP calls are made by Claude sessions —
this script handles the YAML lifecycle around them.

Usage:
    manage-listeners.py list     <engagement.yaml>
    manage-listeners.py validate <engagement.yaml>
    manage-listeners.py plan     <engagement.yaml>
    manage-listeners.py update   <engagement.yaml> <listener-id> <tuoni-id>
    manage-listeners.py reset    <engagement.yaml>

Subcommands:
    list      Show all listener profiles from engagement YAML
    validate  Check listener configs against schema and profile rules
    plan      Output tuoni-mcp tool calls needed to create uncreated listeners
    update    Set tuoni_id for a listener after MCP creation
    reset     Clear all tuoni_ids (re-creation workflow)

Exit codes: 0 = success, 1 = validation error, 2 = usage error
"""

import argparse
import json
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    sys.exit("FATAL: PyYAML not installed — pip install pyyaml")

VALID_PROFILES = {"operational", "sleeper", "lateral"}
VALID_TYPES = {"reverse_https", "reverse_http", "reverse_dns", "bind_smb", "bind_tcp"}
VALID_STATUSES = {"active", "planned", "disabled"}

PROFILE_DEFAULTS = {
    "operational": {"sleep": 30, "jitter": 15},
    "sleeper": {"sleep": 300, "jitter": 40},
    "lateral": {},
}

TYPE_TO_PLUGIN = {
    "reverse_https": "shelldot.listener.agent-reverse-http",
    "reverse_http": "shelldot.listener.agent-reverse-http",
    "reverse_dns": "shelldot.listener.agent-reverse-dns",
    "reverse_tcp": "shelldot.listener.agent-reverse-tcp",
    "bind_smb": "shelldot.listener.agent-bind-smb",
    "bind_tcp": "shelldot.listener.agent-bind-tcp",
}


def load_engagement(path: Path) -> dict:
    with open(path) as f:
        data = yaml.safe_load(f)
    if not isinstance(data, dict):
        sys.exit(f"ERROR: {path} is not a valid engagement YAML")
    return data


def save_engagement(path: Path, data: dict) -> None:
    with open(path, "w") as f:
        yaml.dump(data, f, default_flow_style=False, sort_keys=False, width=120)


def get_listeners(data: dict) -> list:
    listeners = data.get("listeners", [])
    if listeners is None:
        return []
    return listeners


def cmd_list(args: argparse.Namespace) -> int:
    data = load_engagement(args.engagement)
    listeners = get_listeners(data)

    if not listeners:
        print("No listeners defined.")
        return 0

    fmt = "{:<20} {:<12} {:<16} {:<8} {:<10} {:<10}"
    print(fmt.format("ID", "PROFILE", "TYPE", "PORT", "STATUS", "TUONI_ID"))
    print("-" * 80)
    for listener in listeners:
        print(fmt.format(
            listener.get("id", "?"),
            listener.get("profile", "-"),
            listener.get("type", "?"),
            str(listener.get("port", "-")),
            listener.get("status", "?"),
            str(listener.get("tuoni_id") or "-"),
        ))
    return 0


def cmd_validate(args: argparse.Namespace) -> int:
    data = load_engagement(args.engagement)
    listeners = get_listeners(data)
    errors = []
    warnings = []

    if not listeners:
        warnings.append("No listeners[] section — single-listener default will be used")
        for w in warnings:
            print(f"  [WARN] {w}")
        return 0

    ids_seen = set()
    has_operational = False
    has_lateral = False

    for i, listener in enumerate(listeners):
        lid = listener.get("id", f"<index {i}>")

        if not listener.get("id"):
            errors.append(f"Listener at index {i}: missing 'id'")

        if lid in ids_seen:
            errors.append(f"{lid}: duplicate id")
        ids_seen.add(lid)

        ltype = listener.get("type")
        if not ltype:
            errors.append(f"{lid}: missing 'type'")
        elif ltype not in VALID_TYPES:
            errors.append(f"{lid}: invalid type '{ltype}', valid: {VALID_TYPES}")

        profile = listener.get("profile")
        if profile and profile not in VALID_PROFILES:
            errors.append(f"{lid}: invalid profile '{profile}', valid: {VALID_PROFILES}")
        if profile == "operational":
            has_operational = True
        if profile == "lateral":
            has_lateral = True

        status = listener.get("status")
        if not status:
            errors.append(f"{lid}: missing 'status'")
        elif status not in VALID_STATUSES:
            errors.append(f"{lid}: invalid status '{status}', valid: {VALID_STATUSES}")

        if ltype in ("reverse_https", "reverse_http") and not listener.get("port"):
            errors.append(f"{lid}: HTTP(S) listener requires 'port'")

        if ltype == "reverse_dns" and not listener.get("domain"):
            errors.append(f"{lid}: DNS listener requires 'domain'")

        if ltype == "bind_smb" and not listener.get("pipe_name"):
            warnings.append(f"{lid}: SMB listener without 'pipe_name' will use default")

        if profile == "operational" and listener.get("sleep", 0) > 120:
            warnings.append(f"{lid}: operational profile with sleep > 120s is unusual")

        if profile == "sleeper" and listener.get("sleep", 999) < 60:
            warnings.append(f"{lid}: sleeper profile with sleep < 60s defeats purpose")

        if profile == "lateral" and ltype not in ("bind_smb", "bind_tcp"):
            warnings.append(f"{lid}: lateral profile typically uses bind_smb or bind_tcp")

    if not has_operational:
        warnings.append("No listener with 'operational' profile — persist-swarm needs one")

    for e in errors:
        print(f"  [FAIL] {e}")
    for w in warnings:
        print(f"  [WARN] {w}")

    total = len(errors)
    print(f"\n{len(listeners)} listeners, {total} errors, {len(warnings)} warnings")
    return 1 if errors else 0


def build_mcp_config(listener: dict) -> dict:
    """Build tuoni_listener_create configuration from engagement YAML listener entry."""
    ltype = listener["type"]
    config = {}

    if ltype in ("reverse_https", "reverse_http"):
        config["port"] = str(listener.get("port", 443))
        config["https"] = ltype == "reverse_https"
        if listener.get("uris"):
            config["uris"] = listener["uris"]
        if listener.get("cookie"):
            config["cookie"] = listener["cookie"]
        if listener.get("user_agent"):
            config["headers"] = {"User-Agent": listener["user_agent"]}
        if listener.get("sleep") is not None:
            config["sleep"] = listener["sleep"]
        if listener.get("jitter") is not None:
            config["jitter"] = listener["jitter"]
        config["instantResponses"] = False

    elif ltype == "reverse_dns":
        if listener.get("domain"):
            config["domain"] = listener["domain"]
        if listener.get("sleep") is not None:
            config["sleep"] = listener["sleep"]

    elif ltype == "bind_smb":
        if listener.get("pipe_name"):
            config["pipeName"] = listener["pipe_name"]

    elif ltype == "bind_tcp":
        if listener.get("port"):
            config["port"] = str(listener.get("port"))

    return config


def cmd_plan(args: argparse.Namespace) -> int:
    data = load_engagement(args.engagement)
    listeners = get_listeners(data)

    if not listeners:
        print("No listeners to create.")
        return 0

    to_create = [
        l for l in listeners
        if l.get("status") in ("active", "planned") and l.get("tuoni_id") is None
    ]

    if not to_create:
        print("All listeners already have tuoni_id or are disabled.")
        return 0

    print(f"# {len(to_create)} listener(s) need creation via tuoni-mcp\n")

    for listener in to_create:
        lid = listener["id"]
        ltype = listener["type"]
        plugin = TYPE_TO_PLUGIN.get(ltype, f"UNKNOWN:{ltype}")
        config = build_mcp_config(listener)

        print(f"## {lid} ({listener.get('profile', 'unset')} / {ltype})")
        print(f"# MCP tool: tuoni_listener_create")
        print(f"# Plugin:   {plugin}")
        print(f"# Config:")
        print(json.dumps(config, indent=2))
        print(f"# After creation, run:")
        print(f"#   manage-listeners.py update {args.engagement} {lid} <returned-tuoni-id>")
        print()

    return 0


def cmd_update(args: argparse.Namespace) -> int:
    data = load_engagement(args.engagement)
    listeners = get_listeners(data)

    target_id = args.listener_id
    tuoni_id = args.tuoni_id

    for listener in listeners:
        if listener.get("id") == target_id:
            listener["tuoni_id"] = tuoni_id
            save_engagement(Path(args.engagement), data)
            print(f"Updated {target_id}: tuoni_id = {tuoni_id}")
            return 0

    print(f"ERROR: listener '{target_id}' not found in {args.engagement}")
    return 1


def cmd_reset(args: argparse.Namespace) -> int:
    data = load_engagement(args.engagement)
    listeners = get_listeners(data)
    count = 0

    for listener in listeners:
        if listener.get("tuoni_id") is not None:
            listener["tuoni_id"] = None
            count += 1

    if count:
        save_engagement(Path(args.engagement), data)
        print(f"Reset {count} tuoni_id(s) to null.")
    else:
        print("No tuoni_ids to reset.")
    return 0


def main():
    parser = argparse.ArgumentParser(
        description="Manage Tuoni listener profiles from engagement YAML"
    )
    sub = parser.add_subparsers(dest="command")

    p_list = sub.add_parser("list", help="Show listener profiles")
    p_list.add_argument("engagement", help="Path to engagement YAML")

    p_validate = sub.add_parser("validate", help="Validate listener configs")
    p_validate.add_argument("engagement", help="Path to engagement YAML")

    p_plan = sub.add_parser("plan", help="Output MCP creation plan")
    p_plan.add_argument("engagement", help="Path to engagement YAML")

    p_update = sub.add_parser("update", help="Set tuoni_id after creation")
    p_update.add_argument("engagement", help="Path to engagement YAML")
    p_update.add_argument("listener_id", help="Listener id from YAML")
    p_update.add_argument("tuoni_id", type=int, help="Tuoni-side listener ID")

    p_reset = sub.add_parser("reset", help="Clear all tuoni_ids")
    p_reset.add_argument("engagement", help="Path to engagement YAML")

    args = parser.parse_args()
    if not args.command:
        parser.print_help()
        return 2

    dispatch = {
        "list": cmd_list,
        "validate": cmd_validate,
        "plan": cmd_plan,
        "update": cmd_update,
        "reset": cmd_reset,
    }
    return dispatch[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
