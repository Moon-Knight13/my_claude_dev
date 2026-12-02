#!/usr/bin/env python3
"""Generate proxychains4.conf from engagement YAML socks_proxies[].

Reads active SOCKS proxy definitions from engagement YAML and produces
valid proxychains4 configuration. Supports stdout preview, --apply to
write /etc/proxychains4.conf, and --check to validate existing config
matches YAML state.

Usage:
    generate-proxychains.py generate <engagement.yaml>
    generate-proxychains.py generate <engagement.yaml> --apply
    generate-proxychains.py check    <engagement.yaml>

Exit codes: 0 = success, 1 = mismatch/error, 2 = usage error
"""

import argparse
import re
import subprocess
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    print("FATAL: pyyaml not installed — pip install pyyaml", file=sys.stderr)
    sys.exit(2)

PROXYCHAINS_CONF = Path("/etc/proxychains4.conf")
MANAGED_START = "# --- BEGIN engagement-managed proxies ---"
MANAGED_END = "# --- END engagement-managed proxies ---"


def load_proxies(yaml_path: Path) -> list[dict]:
    with open(yaml_path) as f:
        doc = yaml.safe_load(f)
    if not doc or "socks_proxies" not in doc:
        return []
    proxies = doc["socks_proxies"]
    if not isinstance(proxies, list):
        return []
    return proxies


def active_proxies(proxies: list[dict]) -> list[dict]:
    return [p for p in proxies if p.get("status") == "active"]


def proxy_line(proxy: dict) -> str:
    ptype = proxy.get("type", "socks5")
    host = proxy.get("listen_host", "127.0.0.1")
    port = proxy.get("listen_port")
    if port is None:
        raise ValueError(f"proxy '{proxy.get('id', '?')}' missing listen_port")
    return f"{ptype} {host} {port}"


def generate_block(proxies: list[dict]) -> str:
    lines = [MANAGED_START]
    for p in active_proxies(proxies):
        comment = f"# {p['id']}"
        if p.get("reachable_nets"):
            comment += f" -> {', '.join(p['reachable_nets'])}"
        lines.append(comment)
        lines.append(proxy_line(p))
    lines.append(MANAGED_END)
    return "\n".join(lines)


def extract_managed_lines(text: str) -> list[str]:
    in_block = False
    result = []
    for line in text.splitlines():
        if line.strip() == MANAGED_START:
            in_block = True
            continue
        if line.strip() == MANAGED_END:
            in_block = False
            continue
        if in_block and not line.startswith("#"):
            result.append(line.strip())
    return result


def merge_into_config(existing: str, new_block: str) -> str:
    if MANAGED_START in existing:
        pattern = re.escape(MANAGED_START) + r".*?" + re.escape(MANAGED_END)
        return re.sub(pattern, new_block, existing, flags=re.DOTALL)

    lines = existing.rstrip().splitlines()
    proxy_list_idx = None
    for i, line in enumerate(lines):
        if line.strip().lower() == "[proxylist]":
            proxy_list_idx = i
            break

    if proxy_list_idx is not None:
        insert_at = proxy_list_idx + 1
        while insert_at < len(lines) and lines[insert_at].strip() == "":
            insert_at += 1
        lines.insert(insert_at, new_block)
    else:
        lines.extend(["", "[ProxyList]", new_block])

    return "\n".join(lines) + "\n"


def cmd_generate(args):
    yaml_path = Path(args.engagement_yaml)
    if not yaml_path.exists():
        print(f"ERROR: file not found: {yaml_path}", file=sys.stderr)
        return 2

    proxies = load_proxies(yaml_path)
    active = active_proxies(proxies)
    if not active:
        print("No active socks_proxies in engagement YAML.", file=sys.stderr)
        return 0

    block = generate_block(proxies)

    if not args.apply:
        print("[ProxyList]")
        print(block)
        return 0

    if PROXYCHAINS_CONF.exists():
        existing = PROXYCHAINS_CONF.read_text()
    else:
        existing = ""

    merged = merge_into_config(existing, block)

    try:
        PROXYCHAINS_CONF.write_text(merged)
        print(f"Written to {PROXYCHAINS_CONF} ({len(active)} proxies)")
    except PermissionError:
        tmp = Path("/tmp/proxychains4.conf.new")
        tmp.write_text(merged)
        result = subprocess.run(
            ["sudo", "cp", str(tmp), str(PROXYCHAINS_CONF)],
            check=False,
        )
        tmp.unlink(missing_ok=True)
        if result.returncode != 0:
            print("ERROR: sudo cp failed — run with sudo", file=sys.stderr)
            return 1
        print(f"Written to {PROXYCHAINS_CONF} via sudo ({len(active)} proxies)")

    return 0


def cmd_check(args):
    yaml_path = Path(args.engagement_yaml)
    if not yaml_path.exists():
        print(f"ERROR: file not found: {yaml_path}", file=sys.stderr)
        return 2

    proxies = load_proxies(yaml_path)
    active = active_proxies(proxies)
    expected = [proxy_line(p) for p in active]

    if not PROXYCHAINS_CONF.exists():
        if not expected:
            print("OK: no proxies expected, no config file")
            return 0
        print(f"MISMATCH: {PROXYCHAINS_CONF} does not exist but {len(expected)} proxies expected")
        return 1

    existing_text = PROXYCHAINS_CONF.read_text()
    managed = extract_managed_lines(existing_text)

    if managed == expected:
        print(f"OK: {len(expected)} proxies match")
        return 0

    print("MISMATCH:")
    missing = set(expected) - set(managed)
    extra = set(managed) - set(expected)
    for m in missing:
        print(f"  missing: {m}")
    for e in extra:
        print(f"  extra:   {e}")
    return 1


def main():
    parser = argparse.ArgumentParser(
        description="Generate proxychains4.conf from engagement YAML"
    )
    sub = parser.add_subparsers(dest="command")

    gen = sub.add_parser("generate", help="Generate proxychains config")
    gen.add_argument("engagement_yaml")
    gen.add_argument(
        "--apply",
        action="store_true",
        help=f"Write to {PROXYCHAINS_CONF} (may need sudo)",
    )

    chk = sub.add_parser("check", help="Validate config matches YAML")
    chk.add_argument("engagement_yaml")

    args = parser.parse_args()
    if args.command == "generate":
        sys.exit(cmd_generate(args))
    elif args.command == "check":
        sys.exit(cmd_check(args))
    else:
        parser.print_help()
        sys.exit(2)


if __name__ == "__main__":
    main()
