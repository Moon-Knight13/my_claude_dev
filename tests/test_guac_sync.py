#!/usr/bin/env python3
"""Tests for guac-sync.py — Guacamole connection reconciliation."""

import json
import os
import sys
import tempfile
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
import importlib

guac_sync = importlib.import_module("guac-sync")


MINIMAL_ENGAGEMENT = {
    "metadata": {"id": "test-001", "operator": "test"},
    "phase": "recon",
    "targets": [{"hostname": "target1", "ip": "10.0.0.1", "approved": True}],
    "agents": [],
    "cred_refs": [
        {"ref_id": "cred-001", "type": "ssh", "tuoni_cred_id": "tc-aaa"},
    ],
    "findings": [],
    "persistence": [],
    "lateral_moves": [],
    "handoff": "",
    "guacamole_connections": [
        {
            "hostname": "target1",
            "protocol": "rdp",
            "ip": "10.0.0.1",
            "port": 3389,
            "cred_ref": "cred-001",
            "proxy": None,
            "recording": True,
            "status": "active",
        },
    ],
}


def write_yaml(data: dict, path: Path) -> None:
    import yaml

    with open(path, "w") as f:
        yaml.dump(data, f)


@pytest.fixture
def engagement_file(tmp_path):
    path = tmp_path / "engagement.yaml"
    write_yaml(MINIMAL_ENGAGEMENT, path)
    return str(path)


@pytest.fixture
def engagement_with_proxy(tmp_path):
    doc = {
        **MINIMAL_ENGAGEMENT,
        "socks_proxies": [
            {
                "id": "socks-fw",
                "foothold_agent": "agent-fw",
                "listen_host": "127.0.0.1",
                "listen_port": 1080,
                "type": "socks5",
                "status": "active",
                "reachable_nets": ["10.0.0.0/24"],
            },
        ],
        "guacamole_connections": [
            {
                "hostname": "target1",
                "protocol": "rdp",
                "ip": "10.0.0.1",
                "port": 3389,
                "cred_ref": "cred-001",
                "proxy": "socks-fw",
                "recording": True,
                "status": "active",
            },
        ],
    }
    path = tmp_path / "engagement.yaml"
    write_yaml(doc, path)
    return str(path)


@pytest.fixture
def engagement_with_removal(tmp_path):
    doc = {
        **MINIMAL_ENGAGEMENT,
        "guacamole_connections": [
            {
                "hostname": "target1",
                "protocol": "rdp",
                "ip": "10.0.0.1",
                "port": 3389,
                "cred_ref": "cred-001",
                "proxy": None,
                "recording": True,
                "status": "active",
            },
            {
                "hostname": "old-box",
                "protocol": "ssh",
                "ip": "10.0.0.99",
                "port": 22,
                "cred_ref": None,
                "proxy": None,
                "recording": False,
                "status": "removed",
            },
        ],
    }
    path = tmp_path / "engagement.yaml"
    write_yaml(doc, path)
    return str(path)


@pytest.fixture
def engagement_empty_connections(tmp_path):
    doc = {**MINIMAL_ENGAGEMENT, "guacamole_connections": []}
    path = tmp_path / "engagement.yaml"
    write_yaml(doc, path)
    return str(path)


@pytest.fixture
def engagement_vnc(tmp_path):
    doc = {
        **MINIMAL_ENGAGEMENT,
        "guacamole_connections": [
            {
                "hostname": "vnc-host",
                "protocol": "vnc",
                "ip": "10.0.0.5",
                "port": 5900,
                "cred_ref": None,
                "proxy": None,
                "recording": False,
                "status": "active",
            },
        ],
    }
    path = tmp_path / "engagement.yaml"
    write_yaml(doc, path)
    return str(path)


class FakeGuacAPI:
    """Mock Guacamole REST API state."""

    def __init__(self, existing_connections=None, existing_groups=None):
        self.connections = dict(existing_connections or {})
        self.groups = dict(existing_groups or {})
        self._next_conn_id = 100
        self._next_group_id = 200
        self.calls: list[tuple] = []

    def list_connections(self, base_url, token):
        self.calls.append(("list_connections",))
        return dict(self.connections)

    def list_connection_groups(self, base_url, token):
        self.calls.append(("list_connection_groups",))
        return dict(self.groups)

    def create_connection(self, base_url, token, name, protocol, params, parent_id="ROOT"):
        self.calls.append(("create_connection", name, protocol, params))
        cid = str(self._next_conn_id)
        self._next_conn_id += 1
        self.connections[cid] = {
            "name": name,
            "protocol": protocol,
            "parameters": params,
            "parentIdentifier": parent_id,
        }
        return {"identifier": cid}

    def update_connection(self, base_url, token, conn_id, name, protocol, params, parent_id="ROOT"):
        self.calls.append(("update_connection", conn_id, name, params))
        if conn_id in self.connections:
            self.connections[conn_id]["parameters"] = params
            self.connections[conn_id]["name"] = name

    def delete_connection(self, base_url, token, conn_id):
        self.calls.append(("delete_connection", conn_id))
        self.connections.pop(conn_id, None)

    def create_connection_group(self, base_url, token, name, parent_id="ROOT"):
        self.calls.append(("create_connection_group", name))
        gid = str(self._next_group_id)
        self._next_group_id += 1
        self.groups[gid] = {"name": name, "type": "ORGANIZATIONAL"}
        return {"identifier": gid}


def patch_api(fake: FakeGuacAPI):
    return [
        patch.object(guac_sync, "list_connections", fake.list_connections),
        patch.object(guac_sync, "list_connection_groups", fake.list_connection_groups),
        patch.object(guac_sync, "create_connection", fake.create_connection),
        patch.object(guac_sync, "update_connection", fake.update_connection),
        patch.object(guac_sync, "delete_connection", fake.delete_connection),
        patch.object(guac_sync, "create_connection_group", fake.create_connection_group),
    ]


def run_sync(engagement_path, fake, **kwargs):
    patches = patch_api(fake)
    for p in patches:
        p.start()
    try:
        return guac_sync.sync(
            engagement_path,
            base_url="http://fake:8888/guacamole",
            token="fake-token",
            **kwargs,
        )
    finally:
        for p in patches:
            p.stop()


# --- Tests ---


class TestConnectionName:
    def test_rdp(self):
        assert guac_sync.connection_name("fw-target", "rdp") == "eng:fw-target/rdp"

    def test_ssh(self):
        assert guac_sync.connection_name("box", "ssh") == "eng:box/ssh"

    def test_vnc(self):
        assert guac_sync.connection_name("kvm", "vnc") == "eng:kvm/vnc"


class TestBuildParameters:
    def test_rdp_basic(self):
        conn = {
            "hostname": "t1",
            "protocol": "rdp",
            "ip": "10.0.0.1",
            "port": 3389,
            "recording": False,
        }
        params = guac_sync.build_parameters(conn, {})
        assert params["hostname"] == "10.0.0.1"
        assert params["port"] == "3389"
        assert params["security"] == "any"
        assert params["ignore-cert"] == "true"
        assert "recording-path" not in params

    def test_ssh_basic(self):
        conn = {
            "hostname": "t1",
            "protocol": "ssh",
            "ip": "10.0.0.1",
            "port": 22,
            "recording": False,
        }
        params = guac_sync.build_parameters(conn, {})
        assert params["hostname"] == "10.0.0.1"
        assert params["port"] == "22"
        assert "security" not in params

    def test_vnc_basic(self):
        conn = {
            "hostname": "t1",
            "protocol": "vnc",
            "ip": "10.0.0.1",
            "port": 5900,
            "recording": False,
        }
        params = guac_sync.build_parameters(conn, {})
        assert params["hostname"] == "10.0.0.1"
        assert params["port"] == "5900"

    def test_recording_enabled(self):
        conn = {
            "hostname": "t1",
            "protocol": "rdp",
            "ip": "10.0.0.1",
            "port": 3389,
            "recording": True,
        }
        params = guac_sync.build_parameters(conn, {})
        assert params["recording-path"] == "/opt/guacamole/recordings"
        assert params["recording-name"] == "t1-rdp"
        assert params["recording-auto-create-path"] == "true"

    def test_socks_proxy(self):
        conn = {
            "hostname": "t1",
            "protocol": "rdp",
            "ip": "10.0.0.1",
            "port": 3389,
            "proxy": "socks-fw",
            "recording": False,
        }
        proxy_map = {
            "socks-fw": {
                "listen_host": "127.0.0.1",
                "listen_port": 1080,
                "type": "socks5",
            },
        }
        params = guac_sync.build_parameters(conn, proxy_map)
        assert params["proxy-hostname"] == "127.0.0.1"
        assert params["proxy-port"] == "1080"
        assert params["proxy-type"] == "SOCKS5"

    def test_socks4_proxy(self):
        conn = {
            "hostname": "t1",
            "protocol": "ssh",
            "ip": "10.0.0.1",
            "port": 22,
            "proxy": "socks-old",
            "recording": False,
        }
        proxy_map = {
            "socks-old": {
                "listen_host": "127.0.0.1",
                "listen_port": 9050,
                "type": "socks4",
            },
        }
        params = guac_sync.build_parameters(conn, proxy_map)
        assert params["proxy-type"] == "SOCKS4"

    def test_missing_proxy_ignored(self):
        conn = {
            "hostname": "t1",
            "protocol": "rdp",
            "ip": "10.0.0.1",
            "port": 3389,
            "proxy": "nonexistent",
            "recording": False,
        }
        params = guac_sync.build_parameters(conn, {})
        assert "proxy-hostname" not in params


class TestParametersMatch:
    def test_match(self):
        existing = {"parameters": {"hostname": "10.0.0.1", "port": "3389"}}
        desired = {"hostname": "10.0.0.1", "port": "3389"}
        assert guac_sync.parameters_match(existing, desired)

    def test_mismatch(self):
        existing = {"parameters": {"hostname": "10.0.0.1", "port": "3389"}}
        desired = {"hostname": "10.0.0.2", "port": "3389"}
        assert not guac_sync.parameters_match(existing, desired)

    def test_missing_key(self):
        existing = {"parameters": {"hostname": "10.0.0.1"}}
        desired = {"hostname": "10.0.0.1", "port": "3389"}
        assert not guac_sync.parameters_match(existing, desired)

    def test_int_string_coercion(self):
        existing = {"parameters": {"port": 3389}}
        desired = {"port": "3389"}
        assert guac_sync.parameters_match(existing, desired)


class TestFindManagedConnections:
    def test_finds_prefixed(self):
        existing = {
            "1": {"name": "eng:target1/rdp"},
            "2": {"name": "manual-connection"},
            "3": {"name": "eng:target2/ssh"},
        }
        managed = guac_sync.find_managed_connections(existing)
        assert len(managed) == 2
        assert "eng:target1/rdp" in managed
        assert "eng:target2/ssh" in managed

    def test_ignores_non_prefixed(self):
        existing = {"1": {"name": "my-rdp"}}
        managed = guac_sync.find_managed_connections(existing)
        assert len(managed) == 0


class TestBuildProxyMap:
    def test_builds_map(self):
        doc = {
            "socks_proxies": [
                {"id": "socks-fw", "listen_host": "127.0.0.1", "listen_port": 1080},
                {"id": "socks-dc", "listen_host": "127.0.0.1", "listen_port": 1081},
            ]
        }
        pm = guac_sync.build_proxy_map(doc)
        assert len(pm) == 2
        assert pm["socks-fw"]["listen_port"] == 1080

    def test_empty(self):
        assert guac_sync.build_proxy_map({}) == {}
        assert guac_sync.build_proxy_map({"socks_proxies": None}) == {}


class TestSyncCreate:
    def test_creates_new_connection(self, engagement_file):
        fake = FakeGuacAPI()
        actions = run_sync(engagement_file, fake)
        creates = [a for a in actions if a["action"] == "create"]
        assert len(creates) == 1
        assert creates[0]["name"] == "eng:target1/rdp"
        assert creates[0]["protocol"] == "rdp"
        assert len(fake.connections) == 1

    def test_creates_with_proxy(self, engagement_with_proxy):
        fake = FakeGuacAPI()
        actions = run_sync(engagement_with_proxy, fake)
        creates = [a for a in actions if a["action"] == "create"]
        assert len(creates) == 1
        params = creates[0]["params"]
        assert params["proxy-hostname"] == "127.0.0.1"
        assert params["proxy-port"] == "1080"
        assert params["proxy-type"] == "SOCKS5"

    def test_vnc_connection(self, engagement_vnc):
        fake = FakeGuacAPI()
        actions = run_sync(engagement_vnc, fake)
        creates = [a for a in actions if a["action"] == "create"]
        assert len(creates) == 1
        assert creates[0]["name"] == "eng:vnc-host/vnc"


class TestSyncIdempotent:
    def test_no_change_on_second_run(self, engagement_file):
        fake = FakeGuacAPI(
            existing_connections={
                "1": {
                    "name": "eng:target1/rdp",
                    "protocol": "rdp",
                    "parameters": {
                        "hostname": "10.0.0.1",
                        "port": "3389",
                        "security": "any",
                        "ignore-cert": "true",
                        "resize-method": "display-update",
                        "recording-path": "/opt/guacamole/recordings",
                        "recording-name": "target1-rdp",
                        "recording-auto-create-path": "true",
                    },
                    "parentIdentifier": "ROOT",
                },
            }
        )
        actions = run_sync(engagement_file, fake)
        unchanged = [a for a in actions if a["action"] == "unchanged"]
        assert len(unchanged) == 1
        creates = [a for a in actions if a["action"] == "create"]
        assert len(creates) == 0


class TestSyncUpdate:
    def test_updates_changed_connection(self, engagement_file):
        fake = FakeGuacAPI(
            existing_connections={
                "1": {
                    "name": "eng:target1/rdp",
                    "protocol": "rdp",
                    "parameters": {
                        "hostname": "10.0.0.1",
                        "port": "9999",
                    },
                    "parentIdentifier": "ROOT",
                },
            }
        )
        actions = run_sync(engagement_file, fake)
        updates = [a for a in actions if a["action"] == "update"]
        assert len(updates) == 1
        assert updates[0]["id"] == "1"


class TestSyncDelete:
    def test_deletes_removed_connection(self, engagement_with_removal):
        fake = FakeGuacAPI(
            existing_connections={
                "1": {"name": "eng:target1/rdp", "protocol": "rdp", "parameters": {}},
                "2": {"name": "eng:old-box/ssh", "protocol": "ssh", "parameters": {}},
            }
        )
        actions = run_sync(engagement_with_removal, fake)
        deletes = [a for a in actions if a["action"] == "delete"]
        assert len(deletes) == 1
        assert deletes[0]["name"] == "eng:old-box/ssh"
        assert "2" not in fake.connections

    def test_removed_nonexistent_is_noop(self, engagement_with_removal):
        fake = FakeGuacAPI()
        actions = run_sync(engagement_with_removal, fake)
        deletes = [a for a in actions if a["action"] == "delete"]
        assert len(deletes) == 0


class TestSyncEmpty:
    def test_empty_connections_no_actions(self, engagement_empty_connections):
        fake = FakeGuacAPI()
        actions = run_sync(engagement_empty_connections, fake)
        assert actions == []


class TestSyncDryRun:
    def test_dry_run_no_mutations(self, engagement_file):
        fake = FakeGuacAPI()
        actions = run_sync(engagement_file, fake, dry_run=True)
        creates = [a for a in actions if a["action"] == "create"]
        assert len(creates) == 1
        assert len(fake.connections) == 0

    def test_dry_run_no_deletes(self, engagement_with_removal):
        fake = FakeGuacAPI(
            existing_connections={
                "2": {"name": "eng:old-box/ssh", "protocol": "ssh", "parameters": {}},
            }
        )
        actions = run_sync(engagement_with_removal, fake, dry_run=True)
        deletes = [a for a in actions if a["action"] == "delete"]
        assert len(deletes) == 1
        assert "2" in fake.connections


class TestSyncGroup:
    def test_creates_group_if_missing(self, engagement_file):
        fake = FakeGuacAPI()
        actions = run_sync(engagement_file, fake, group_name="Engagement-001")
        group_actions = [a for a in actions if a["action"] == "group"]
        assert len(group_actions) == 1
        assert group_actions[0]["name"] == "Engagement-001"

    def test_reuses_existing_group(self, engagement_file):
        fake = FakeGuacAPI(
            existing_groups={"50": {"name": "Engagement-001", "type": "ORGANIZATIONAL"}}
        )
        actions = run_sync(engagement_file, fake, group_name="Engagement-001")
        create_group_calls = [
            c for c in fake.calls if c[0] == "create_connection_group"
        ]
        assert len(create_group_calls) == 0


class TestLoadEngagement:
    def test_missing_file(self):
        with pytest.raises(FileNotFoundError):
            guac_sync.load_engagement("/nonexistent/engagement.yaml")

    def test_empty_file(self, tmp_path):
        path = tmp_path / "empty.yaml"
        path.write_text("")
        with pytest.raises(ValueError, match="empty"):
            guac_sync.load_engagement(str(path))


class TestBuildGuacUrl:
    def test_url_format(self):
        url = guac_sync.build_guac_url("10.0.0.1", 8888)
        assert url == "http://10.0.0.1:8888/guacamole"
