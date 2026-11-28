#!/usr/bin/env python3
"""Reconcile Guacamole connections with engagement YAML.

Reads guacamole_connections[] from an engagement YAML file and creates,
updates, or removes connections in Guacamole via its REST API. Idempotent —
running twice with the same input produces the same state.

Usage:
    guac-sync.py <engagement.yaml> [--dry-run] [--group NAME]
    guac-sync.py <engagement.yaml> --dry-run --verbose

Environment variables (read from .env via load-env.sh at runtime):
    SPOKE_KALI_HOST          Kali spoke hostname/IP
    GUACAMOLE_PORT           Guacamole web port (default: 8888)
    GUACAMOLE_ADMIN_PASSWORD Admin password (required)

Exit codes:
    0 — sync complete (or dry-run report printed)
    1 — sync errors
    2 — usage / config errors
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

try:
    import yaml
except ImportError:
    sys.exit("FATAL: PyYAML not installed — pip install pyyaml")

SCRIPT_DIR = Path(__file__).resolve().parent
RECORDING_PATH = "/opt/guacamole/recordings"
_ALLOWED_SCHEMES = frozenset(("http", "https"))


def _safe_urlopen(req: urllib.request.Request, *, timeout: int = 30):
    parsed = urllib.parse.urlparse(req.full_url)
    if parsed.scheme not in _ALLOWED_SCHEMES:
        raise ValueError(f"Blocked URL scheme: {parsed.scheme!r}")
    return urllib.request.urlopen(req, timeout=timeout)  # nosemgrep: dynamic-urllib-use-detected

GUAC_DATA_SOURCE = "postgresql"
CONNECTION_NAME_PREFIX = "eng:"


def build_guac_url(host: str, port: int) -> str:
    return f"http://{host}:{port}/guacamole"


def api_request(
    base_url: str,
    path: str,
    token: str,
    method: str = "GET",
    data: dict | None = None,
) -> dict | list | None:
    url = f"{base_url}/api/session/data/{GUAC_DATA_SOURCE}/{path}"
    sep = "&" if "?" in url else "?"
    url = f"{url}{sep}token={token}"

    body = None
    headers = {"Content-Type": "application/json"}
    if data is not None:
        body = json.dumps(data).encode()

    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with _safe_urlopen(req, timeout=30) as resp:
            content = resp.read()
            if content:
                return json.loads(content)
            return None
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode(errors="replace") if exc.fp else ""
        raise RuntimeError(
            f"API {method} {path} returned {exc.code}: {detail}"
        ) from exc


def authenticate(base_url: str, username: str, password: str) -> str:
    url = f"{base_url}/api/tokens"
    data = urllib.parse.urlencode(
        {"username": username, "password": password}
    ).encode()
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        method="POST",
    )
    try:
        with _safe_urlopen(req, timeout=30) as resp:
            result = json.loads(resp.read())
            return result["authToken"]
    except (urllib.error.HTTPError, KeyError) as exc:
        raise RuntimeError(f"Guacamole auth failed: {exc}") from exc


def list_connections(base_url: str, token: str) -> dict:
    result = api_request(base_url, "connections", token)
    if result is None:
        return {}
    return result


def list_connection_groups(base_url: str, token: str) -> dict:
    result = api_request(base_url, "connectionGroups", token)
    if result is None:
        return {}
    return result


def create_connection_group(
    base_url: str, token: str, name: str, parent_id: str = "ROOT"
) -> dict:
    payload = {
        "parentIdentifier": parent_id,
        "name": name,
        "type": "ORGANIZATIONAL",
    }
    return api_request(base_url, "connectionGroups", token, "POST", payload)


def create_connection(
    base_url: str,
    token: str,
    name: str,
    protocol: str,
    parameters: dict,
    parent_id: str = "ROOT",
) -> dict:
    payload = {
        "parentIdentifier": parent_id,
        "name": name,
        "protocol": protocol,
        "parameters": parameters,
        "attributes": {"max-connections": "2", "max-connections-per-user": "2"},
    }
    return api_request(base_url, "connections", token, "POST", payload)


def update_connection(
    base_url: str,
    token: str,
    conn_id: str,
    name: str,
    protocol: str,
    parameters: dict,
    parent_id: str = "ROOT",
) -> None:
    payload = {
        "identifier": conn_id,
        "parentIdentifier": parent_id,
        "name": name,
        "protocol": protocol,
        "parameters": parameters,
        "attributes": {"max-connections": "2", "max-connections-per-user": "2"},
    }
    api_request(base_url, f"connections/{conn_id}", token, "PUT", payload)


def delete_connection(base_url: str, token: str, conn_id: str) -> None:
    api_request(base_url, f"connections/{conn_id}", token, "DELETE")


def connection_name(hostname: str, protocol: str) -> str:
    return f"{CONNECTION_NAME_PREFIX}{hostname}/{protocol}"


def build_parameters(
    conn: dict,
    proxy_map: dict,
) -> dict:
    params: dict[str, str] = {
        "hostname": conn["ip"],
        "port": str(conn["port"]),
    }

    protocol = conn["protocol"]
    if protocol == "rdp":
        params["security"] = "any"
        params["ignore-cert"] = "true"
        params["resize-method"] = "display-update"
    elif protocol == "ssh":
        pass
    elif protocol == "vnc":
        pass

    if conn.get("recording"):
        params["recording-path"] = RECORDING_PATH
        params["recording-name"] = f"{conn['hostname']}-{protocol}"
        params["recording-auto-create-path"] = "true"

    proxy_id = conn.get("proxy")
    if proxy_id and proxy_id in proxy_map:
        proxy = proxy_map[proxy_id]
        params["proxy-hostname"] = proxy["listen_host"]
        params["proxy-port"] = str(proxy["listen_port"])
        proxy_type = proxy.get("type", "socks5")
        params["proxy-type"] = proxy_type.upper()

    return params


def parameters_match(existing: dict, desired: dict) -> bool:
    existing_params = existing.get("parameters", {})
    for key, value in desired.items():
        if str(existing_params.get(key, "")) != str(value):
            return False
    return True


def load_engagement(filepath: str) -> dict:
    path = Path(filepath)
    if not path.exists():
        raise FileNotFoundError(f"engagement file not found: {filepath}")
    with open(path) as f:
        doc = yaml.safe_load(f)
    if doc is None:
        raise ValueError("empty engagement YAML")
    return doc


def build_proxy_map(doc: dict) -> dict:
    proxies = {}
    for proxy in doc.get("socks_proxies") or []:
        pid = proxy.get("id")
        if pid:
            proxies[pid] = proxy
    return proxies


def find_managed_connections(existing: dict) -> dict:
    managed = {}
    for conn_id, conn in existing.items():
        name = conn.get("name", "")
        if name.startswith(CONNECTION_NAME_PREFIX):
            managed[name] = {**conn, "identifier": conn_id}
    return managed


def find_or_create_group(
    base_url: str,
    token: str,
    group_name: str,
    existing_groups: dict,
    dry_run: bool,
) -> str | None:
    for gid, group in existing_groups.items():
        if group.get("name") == group_name:
            return gid
    if dry_run:
        return None
    result = create_connection_group(base_url, token, group_name)
    return result.get("identifier")


def sync(
    engagement_path: str,
    dry_run: bool = False,
    group_name: str | None = None,
    verbose: bool = False,
    base_url: str | None = None,
    token: str | None = None,
) -> list[dict]:
    doc = load_engagement(engagement_path)
    connections = doc.get("guacamole_connections") or []
    if not connections:
        if verbose:
            print("No guacamole_connections in engagement YAML")
        return []

    proxy_map = build_proxy_map(doc)
    actions: list[dict] = []

    if base_url is None or token is None:
        host = os.environ.get("SPOKE_KALI_HOST")
        port = int(os.environ.get("GUACAMOLE_PORT", "8888"))
        password = os.environ.get("GUACAMOLE_ADMIN_PASSWORD")
        if not host:
            raise RuntimeError("SPOKE_KALI_HOST not set")
        if not password:
            raise RuntimeError("GUACAMOLE_ADMIN_PASSWORD not set")
        base_url = build_guac_url(host, port)
        token = authenticate(base_url, "guacadmin", password)

    existing = list_connections(base_url, token)
    managed = find_managed_connections(existing)

    group_id = "ROOT"
    if group_name:
        existing_groups = list_connection_groups(base_url, token)
        gid = find_or_create_group(
            base_url, token, group_name, existing_groups, dry_run
        )
        if gid:
            group_id = gid
        if not dry_run and gid:
            actions.append({"action": "group", "name": group_name, "id": gid})

    desired_names: set[str] = set()

    for conn in connections:
        name = connection_name(conn["hostname"], conn["protocol"])
        params = build_parameters(conn, proxy_map)

        if conn.get("status") == "removed":
            if name in managed:
                actions.append({
                    "action": "delete",
                    "name": name,
                    "id": managed[name]["identifier"],
                })
                if not dry_run:
                    delete_connection(
                        base_url, token, managed[name]["identifier"]
                    )
            continue

        desired_names.add(name)

        if name in managed:
            existing_conn = managed[name]
            if not parameters_match(existing_conn, params):
                actions.append({
                    "action": "update",
                    "name": name,
                    "id": existing_conn["identifier"],
                    "params": params,
                })
                if not dry_run:
                    update_connection(
                        base_url,
                        token,
                        existing_conn["identifier"],
                        name,
                        conn["protocol"],
                        params,
                        group_id,
                    )
            else:
                actions.append({"action": "unchanged", "name": name})
        else:
            actions.append({
                "action": "create",
                "name": name,
                "protocol": conn["protocol"],
                "params": params,
            })
            if not dry_run:
                create_connection(
                    base_url, token, name, conn["protocol"], params, group_id
                )

    return actions


def print_actions(actions: list[dict], dry_run: bool) -> None:
    prefix = "[DRY-RUN] " if dry_run else ""
    for act in actions:
        action = act["action"]
        name = act.get("name", "")
        if action == "create":
            print(f"{prefix}CREATE {name} ({act.get('protocol', '?')})")
        elif action == "update":
            print(f"{prefix}UPDATE {name}")
        elif action == "delete":
            print(f"{prefix}DELETE {name}")
        elif action == "group":
            print(f"{prefix}GROUP  {name} -> {act.get('id', '?')}")
        elif action == "unchanged":
            print(f"{prefix}OK     {name}")


def main():
    parser = argparse.ArgumentParser(
        description="Reconcile Guacamole connections with engagement YAML"
    )
    parser.add_argument("engagement", help="Path to engagement YAML file")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show planned changes without applying",
    )
    parser.add_argument(
        "--group",
        default=None,
        help="Guacamole connection group name (created if missing)",
    )
    parser.add_argument(
        "--verbose", "-v", action="store_true", help="Verbose output"
    )
    args = parser.parse_args()

    try:
        actions = sync(
            args.engagement,
            dry_run=args.dry_run,
            group_name=args.group,
            verbose=args.verbose,
        )
        print_actions(actions, args.dry_run)
        changes = [a for a in actions if a["action"] not in ("unchanged", "group")]
        if args.dry_run:
            print(f"\n{len(changes)} change(s) planned")
        else:
            print(f"\n{len(changes)} change(s) applied")
    except (FileNotFoundError, ValueError, RuntimeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
