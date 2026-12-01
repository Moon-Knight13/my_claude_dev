"""SQLite-backed engagement graph store.

One DB file per engagement at ~/.engagements/<id>.db.
Thread-safe via BEGIN IMMEDIATE for claim operations.
"""

from __future__ import annotations

import json
import os
import shutil
import sqlite3
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from engagement_graph.schema import init_schema

ENGAGEMENTS_DIR = Path.home() / ".engagements"


def _now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _gen_id(prefix: str = "") -> str:
    short = uuid.uuid4().hex[:12]
    return f"{prefix}{short}" if prefix else short


class EngagementStore:
    """Single-engagement graph store backed by SQLite."""

    def __init__(self, engagement_id: str, db_path: Path | None = None):
        self.engagement_id = engagement_id
        self.db_path = db_path or (ENGAGEMENTS_DIR / f"{engagement_id}.db")
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._conn: sqlite3.Connection | None = None

    @property
    def conn(self) -> sqlite3.Connection:
        if self._conn is None:
            self._conn = sqlite3.connect(
                str(self.db_path),
                timeout=30,
                isolation_level="DEFERRED",
            )
            self._conn.row_factory = sqlite3.Row
            self._conn.execute("PRAGMA journal_mode = WAL")
            self._conn.execute("PRAGMA foreign_keys = ON")
        return self._conn

    def init(
        self,
        scope: dict[str, Any] | None = None,
        targets: list[dict[str, Any]] | None = None,
    ) -> dict[str, Any]:
        """Initialize engagement DB, seed assets from target list."""
        init_schema(self.conn)

        self.conn.execute(
            "INSERT OR REPLACE INTO meta (key, value) VALUES ('engagement_id', ?)",
            (self.engagement_id,),
        )
        self.conn.execute(
            "INSERT OR REPLACE INTO meta (key, value) VALUES ('created_at', ?)",
            (_now(),),
        )
        if scope:
            self.conn.execute(
                "INSERT OR REPLACE INTO meta (key, value) VALUES ('scope', ?)",
                (json.dumps(scope),),
            )

        seeded = 0
        if targets:
            for t in targets:
                asset_id = t.get("id") or _gen_id("host-")
                self.conn.execute(
                    """INSERT OR IGNORE INTO assets
                       (id, asset_type, address, hostname, platform, data, source)
                       VALUES (?, 'host', ?, ?, ?, ?, ?)""",
                    (
                        asset_id,
                        t.get("address") or t.get("ip"),
                        t.get("hostname"),
                        t.get("platform"),
                        json.dumps({k: v for k, v in t.items()
                                    if k not in ("id", "address", "ip", "hostname", "platform")}),
                        t.get("source", "providentia"),
                    ),
                )
                seeded += 1

        self.conn.commit()
        return {
            "engagement_id": self.engagement_id,
            "db_path": str(self.db_path),
            "assets_seeded": seeded,
            "status": "initialized",
        }

    def plan(self, intents: list[dict[str, Any]]) -> list[dict[str, Any]]:
        """Write structured intents. Returns intent IDs."""
        results = []
        for intent in intents:
            intent_id = intent.get("id") or _gen_id("intent-")
            self.conn.execute(
                """INSERT INTO intents
                   (id, target_id, technique, priority, depends_on, opsec, source)
                   VALUES (?, ?, ?, ?, ?, ?, ?)""",
                (
                    intent_id,
                    intent.get("target_id") or intent.get("target"),
                    intent["technique"],
                    intent.get("priority", 5),
                    json.dumps(intent.get("depends_on", [])),
                    json.dumps(intent.get("opsec", {})),
                    intent.get("source"),
                ),
            )
            results.append({"id": intent_id, "technique": intent["technique"]})
        self.conn.commit()
        return results

    def claim(self, worker_id: str) -> dict[str, Any] | None:
        """Atomically claim next unclaimed intent for worker.

        Uses BEGIN IMMEDIATE for serialized access — equivalent to
        SELECT FOR UPDATE SKIP LOCKED at our concurrency level.
        """
        cursor = self.conn.cursor()
        try:
            cursor.execute("BEGIN IMMEDIATE")

            row = cursor.execute(
                """SELECT i.id, i.target_id, i.technique, i.priority, i.opsec, i.source,
                          a.address, a.hostname, a.platform
                   FROM intents i
                   LEFT JOIN assets a ON i.target_id = a.id
                   WHERE i.status = 'pending'
                     AND (i.depends_on = '[]'
                          OR NOT EXISTS (
                              SELECT 1 FROM intents dep
                              WHERE dep.id IN (
                                  SELECT value FROM json_each(i.depends_on)
                              )
                              AND dep.status NOT IN ('done', 'skipped')
                          ))
                   ORDER BY i.priority ASC, i.created_at ASC
                   LIMIT 1""",
            ).fetchone()

            if row is None:
                self.conn.rollback()
                return None

            now = _now()
            cursor.execute(
                """UPDATE intents
                   SET status = 'claimed', claimed_by = ?, claimed_at = ?, updated_at = ?
                   WHERE id = ?""",
                (worker_id, now, now, row["id"]),
            )
            self.conn.commit()

            return {
                "intent_id": row["id"],
                "target_id": row["target_id"],
                "technique": row["technique"],
                "priority": row["priority"],
                "opsec": json.loads(row["opsec"]) if row["opsec"] else {},
                "source": row["source"],
                "target": {
                    "address": row["address"],
                    "hostname": row["hostname"],
                    "platform": row["platform"],
                } if row["address"] or row["hostname"] else None,
            }
        except Exception:
            self.conn.rollback()
            raise

    def write_finding(
        self,
        intent_id: str,
        finding_type: str,
        title: str,
        severity: str = "info",
        asset_id: str | None = None,
        data: dict[str, Any] | None = None,
        worker_id: str | None = None,
        intent_status: str = "done",
    ) -> dict[str, Any]:
        """Write a finding and update intent status. Returns notification payload."""
        finding_id = _gen_id("find-")
        now = _now()

        self.conn.execute(
            """INSERT INTO findings
               (id, intent_id, asset_id, finding_type, severity, title, data, created_at, created_by)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""",
            (
                finding_id,
                intent_id,
                asset_id,
                finding_type,
                severity,
                title,
                json.dumps(data or {}),
                now,
                worker_id,
            ),
        )

        self.conn.execute(
            """UPDATE intents SET status = ?, result = ?, completed_at = ?, updated_at = ?
               WHERE id = ?""",
            (
                intent_status,
                json.dumps({"finding_id": finding_id, "title": title}),
                now,
                now,
                intent_id,
            ),
        )
        self.conn.commit()

        return {
            "finding_id": finding_id,
            "intent_id": intent_id,
            "type": finding_type,
            "severity": severity,
            "title": title,
            "notification": "replan_needed",
        }

    def write_asset(
        self,
        asset_type: str,
        address: str | None = None,
        hostname: str | None = None,
        platform: str | None = None,
        parent_id: str | None = None,
        data: dict[str, Any] | None = None,
        source: str = "scan",
    ) -> dict[str, Any]:
        """Write a discovered asset to the graph."""
        asset_id = _gen_id(f"{asset_type[:4]}-")
        self.conn.execute(
            """INSERT INTO assets
               (id, asset_type, address, hostname, platform, parent_id, data, source)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
            (asset_id, asset_type, address, hostname, platform, parent_id,
             json.dumps(data or {}), source),
        )
        self.conn.commit()
        return {"asset_id": asset_id, "asset_type": asset_type}

    def read(
        self,
        query_type: str = "status",
        asset_id: str | None = None,
        intent_id: str | None = None,
        finding_type: str | None = None,
        status: str | None = None,
    ) -> dict[str, Any]:
        """Query graph state."""
        if query_type == "status":
            return self._read_status()
        elif query_type == "assets":
            return self._read_assets(asset_id)
        elif query_type == "intents":
            return self._read_intents(status)
        elif query_type == "findings":
            return self._read_findings(asset_id, finding_type)
        elif query_type == "available_work":
            return self._read_available_work()
        elif query_type == "intent_detail":
            return self._read_intent_detail(intent_id)
        else:
            return {"error": f"Unknown query_type: {query_type}"}

    def _read_status(self) -> dict[str, Any]:
        counts = {}
        for row in self.conn.execute(
            "SELECT status, COUNT(*) as n FROM intents GROUP BY status"
        ):
            counts[row["status"]] = row["n"]

        asset_count = self.conn.execute("SELECT COUNT(*) as n FROM assets").fetchone()["n"]
        finding_count = self.conn.execute("SELECT COUNT(*) as n FROM findings").fetchone()["n"]

        return {
            "engagement_id": self.engagement_id,
            "intent_counts": counts,
            "total_assets": asset_count,
            "total_findings": finding_count,
        }

    def _read_assets(self, asset_id: str | None) -> dict[str, Any]:
        if asset_id:
            row = self.conn.execute(
                "SELECT * FROM assets WHERE id = ?", (asset_id,)
            ).fetchone()
            if not row:
                return {"error": f"Asset {asset_id} not found"}
            return dict(row)

        rows = self.conn.execute(
            "SELECT id, asset_type, address, hostname, platform, source FROM assets ORDER BY created_at"
        ).fetchall()
        return {"assets": [dict(r) for r in rows]}

    def _read_intents(self, status: str | None) -> dict[str, Any]:
        if status:
            rows = self.conn.execute(
                """SELECT id, target_id, technique, priority, status, claimed_by, source
                   FROM intents WHERE status = ? ORDER BY priority ASC""",
                (status,),
            ).fetchall()
        else:
            rows = self.conn.execute(
                """SELECT id, target_id, technique, priority, status, claimed_by, source
                   FROM intents ORDER BY priority ASC""",
            ).fetchall()
        return {"intents": [dict(r) for r in rows]}

    def _read_findings(self, asset_id: str | None, finding_type: str | None) -> dict[str, Any]:
        query = "SELECT * FROM findings WHERE 1=1"
        params: list[Any] = []
        if asset_id:
            query += " AND asset_id = ?"
            params.append(asset_id)
        if finding_type:
            query += " AND finding_type = ?"
            params.append(finding_type)
        query += " ORDER BY created_at DESC"

        rows = self.conn.execute(query, params).fetchall()
        return {"findings": [dict(r) for r in rows]}

    def _read_available_work(self) -> dict[str, Any]:
        rows = self.conn.execute(
            """SELECT i.id, i.target_id, i.technique, i.priority, i.opsec,
                      a.address, a.hostname
               FROM intents i
               LEFT JOIN assets a ON i.target_id = a.id
               WHERE i.status = 'pending'
                 AND (i.depends_on = '[]'
                      OR NOT EXISTS (
                          SELECT 1 FROM intents dep
                          WHERE dep.id IN (
                              SELECT value FROM json_each(i.depends_on)
                          )
                          AND dep.status NOT IN ('done', 'skipped')
                      ))
               ORDER BY i.priority ASC""",
        ).fetchall()
        return {
            "available_intents": [
                {
                    "id": r["id"],
                    "target_id": r["target_id"],
                    "technique": r["technique"],
                    "priority": r["priority"],
                    "target_address": r["address"],
                    "target_hostname": r["hostname"],
                }
                for r in rows
            ],
            "count": len(rows),
        }

    def _read_intent_detail(self, intent_id: str | None) -> dict[str, Any]:
        if not intent_id:
            return {"error": "intent_id required for intent_detail query"}
        row = self.conn.execute(
            "SELECT * FROM intents WHERE id = ?", (intent_id,)
        ).fetchone()
        if not row:
            return {"error": f"Intent {intent_id} not found"}
        result = dict(row)
        findings = self.conn.execute(
            "SELECT * FROM findings WHERE intent_id = ?", (intent_id,)
        ).fetchall()
        result["findings"] = [dict(f) for f in findings]
        return result

    def close(self) -> dict[str, Any]:
        """Archive engagement. Produce markdown summary."""
        status = self._read_status()

        assets = self.conn.execute(
            "SELECT id, asset_type, hostname, address, platform FROM assets"
        ).fetchall()
        findings = self.conn.execute(
            """SELECT f.title, f.finding_type, f.severity, f.data,
                      a.hostname, a.address
               FROM findings f
               LEFT JOIN assets a ON f.asset_id = a.id
               ORDER BY
                   CASE f.severity
                       WHEN 'critical' THEN 1
                       WHEN 'high' THEN 2
                       WHEN 'medium' THEN 3
                       WHEN 'low' THEN 4
                       ELSE 5
                   END""",
        ).fetchall()
        intents = self.conn.execute(
            "SELECT technique, status, target_id, result FROM intents"
        ).fetchall()

        lines = [
            f"# Engagement Close: {self.engagement_id}",
            f"",
            f"**Closed:** {_now()}",
            f"",
            f"## Summary",
            f"",
            f"- Assets: {status['total_assets']}",
            f"- Findings: {status['total_findings']}",
            f"- Intents: {json.dumps(status['intent_counts'])}",
            f"",
            f"## Assets",
            f"",
        ]
        for a in assets:
            host = a["hostname"] or a["address"] or a["id"]
            lines.append(f"- **{host}** ({a['asset_type']}, {a['platform'] or 'unknown'})")

        lines.extend(["", "## Findings", ""])
        for f in findings:
            host = f["hostname"] or f["address"] or "unknown"
            lines.append(f"- [{f['severity'].upper()}] {f['title']} — {host} ({f['finding_type']})")

        lines.extend(["", "## Intent Results", ""])
        for i in intents:
            lines.append(f"- {i['technique']}: {i['status']}")

        markdown = "\n".join(lines) + "\n"

        archive_dir = ENGAGEMENTS_DIR / "archive"
        archive_dir.mkdir(parents=True, exist_ok=True)
        archive_path = archive_dir / f"{self.engagement_id}.db"
        if self._conn:
            self._conn.close()
            self._conn = None
        shutil.move(str(self.db_path), str(archive_path))

        return {
            "engagement_id": self.engagement_id,
            "status": "closed",
            "archive_path": str(archive_path),
            "markdown_summary": markdown,
        }

    def __del__(self):
        if self._conn:
            self._conn.close()
