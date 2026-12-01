"""Tests for engagement graph store — including concurrent claim test."""

from __future__ import annotations

import json
import threading
from pathlib import Path
from tempfile import TemporaryDirectory

import pytest

from engagement_graph.store import EngagementStore


@pytest.fixture
def store(tmp_path: Path) -> EngagementStore:
    db_path = tmp_path / "test.db"
    s = EngagementStore("test-engagement", db_path=db_path)
    s.init(
        scope={"environment": "test"},
        targets=[
            {"id": "host-1", "address": "10.0.1.1", "hostname": "web01", "platform": "linux"},
            {"id": "host-2", "address": "10.0.1.2", "hostname": "db01", "platform": "linux"},
            {"id": "host-3", "address": "10.0.1.3", "hostname": "dc01", "platform": "windows"},
        ],
    )
    return s


def test_init_seeds_assets(store: EngagementStore):
    result = store.read("assets")
    assert len(result["assets"]) == 3
    hostnames = {a["hostname"] for a in result["assets"]}
    assert hostnames == {"web01", "db01", "dc01"}


def test_plan_creates_intents(store: EngagementStore):
    intents = store.plan([
        {"target_id": "host-1", "technique": "nmap-scan", "priority": 1},
        {"target_id": "host-2", "technique": "ssh-default-creds", "priority": 2},
    ])
    assert len(intents) == 2
    assert intents[0]["technique"] == "nmap-scan"

    result = store.read("intents")
    assert len(result["intents"]) == 2


def test_claim_returns_highest_priority(store: EngagementStore):
    store.plan([
        {"target_id": "host-1", "technique": "low-pri", "priority": 5},
        {"target_id": "host-2", "technique": "high-pri", "priority": 1},
    ])
    claimed = store.claim("worker-1")
    assert claimed is not None
    assert claimed["technique"] == "high-pri"


def test_claim_returns_none_when_empty(store: EngagementStore):
    result = store.claim("worker-1")
    assert result is None


def test_claim_respects_dependencies(store: EngagementStore):
    intents = store.plan([
        {"id": "scan-1", "target_id": "host-1", "technique": "nmap-scan", "priority": 1},
        {"id": "exploit-1", "target_id": "host-1", "technique": "exploit", "priority": 2,
         "depends_on": ["scan-1"]},
    ])
    claimed = store.claim("worker-1")
    assert claimed["technique"] == "nmap-scan"

    second = store.claim("worker-2")
    assert second is None

    store.write_finding(
        intent_id="scan-1", finding_type="service", title="SSH open",
        worker_id="worker-1",
    )

    third = store.claim("worker-2")
    assert third is not None
    assert third["technique"] == "exploit"


def test_write_finding_creates_finding(store: EngagementStore):
    store.plan([{"target_id": "host-1", "technique": "scan", "priority": 1}])
    claimed = store.claim("worker-1")

    result = store.write_finding(
        intent_id=claimed["intent_id"],
        finding_type="vulnerability",
        title="CVE-2024-1234 found",
        severity="high",
        asset_id="host-1",
        data={"cve": "CVE-2024-1234"},
        worker_id="worker-1",
    )
    assert result["notification"] == "replan_needed"

    findings = store.read("findings", asset_id="host-1")
    assert len(findings["findings"]) == 1


def test_write_asset_discovery(store: EngagementStore):
    asset = store.write_asset(
        asset_type="service",
        address="10.0.1.1:8080",
        parent_id="host-1",
        data={"service": "http", "version": "Apache 2.4.49"},
    )
    assert asset["asset_type"] == "service"

    all_assets = store.read("assets")
    assert len(all_assets["assets"]) == 4


def test_read_available_work(store: EngagementStore):
    store.plan([
        {"target_id": "host-1", "technique": "scan-1", "priority": 1},
        {"target_id": "host-2", "technique": "scan-2", "priority": 2},
    ])
    store.claim("worker-1")

    available = store.read("available_work")
    assert available["count"] == 1
    assert available["available_intents"][0]["technique"] == "scan-2"


def test_read_status(store: EngagementStore):
    store.plan([
        {"target_id": "host-1", "technique": "scan", "priority": 1},
        {"target_id": "host-2", "technique": "exploit", "priority": 2},
    ])
    store.claim("worker-1")

    status = store.read("status")
    assert status["intent_counts"]["pending"] == 1
    assert status["intent_counts"]["claimed"] == 1
    assert status["total_assets"] == 3


def test_close_produces_summary(store: EngagementStore):
    store.plan([{"target_id": "host-1", "technique": "scan", "priority": 1}])
    claimed = store.claim("worker-1")
    store.write_finding(
        intent_id=claimed["intent_id"],
        finding_type="service",
        title="SSH found",
        worker_id="worker-1",
    )

    result = store.close()
    assert result["status"] == "closed"
    assert "# Engagement Close" in result["markdown_summary"]
    assert "SSH found" in result["markdown_summary"]


def test_concurrent_claims_no_collisions(tmp_path: Path):
    """5 concurrent workers claiming from 20 intents — zero collisions."""
    db_path = tmp_path / "concurrent.db"
    store = EngagementStore("concurrent-test", db_path=db_path)
    store.init(targets=[
        {"id": f"host-{i}", "address": f"10.0.1.{i}", "hostname": f"target-{i}", "platform": "linux"}
        for i in range(20)
    ])
    store.plan([
        {"target_id": f"host-{i}", "technique": f"scan-{i}", "priority": i + 1}
        for i in range(20)
    ])
    if store._conn:
        store._conn.close()
        store._conn = None

    claimed_intents: list[str] = []
    lock = threading.Lock()
    errors: list[str] = []

    def worker(worker_id: str):
        worker_store = EngagementStore("concurrent-test", db_path=db_path)
        try:
            while True:
                result = worker_store.claim(worker_id)
                if result is None:
                    break
                with lock:
                    claimed_intents.append(result["intent_id"])
                worker_store.write_finding(
                    intent_id=result["intent_id"],
                    finding_type="service",
                    title=f"Result from {worker_id}",
                    worker_id=worker_id,
                )
        except Exception as e:
            with lock:
                errors.append(f"{worker_id}: {e}")
        finally:
            if worker_store._conn:
                worker_store._conn.close()

    threads = [threading.Thread(target=worker, args=(f"worker-{i}",)) for i in range(5)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(timeout=30)

    assert not errors, f"Worker errors: {errors}"
    assert len(claimed_intents) == 20, f"Expected 20 claims, got {len(claimed_intents)}"
    assert len(set(claimed_intents)) == 20, "Duplicate claims detected"
