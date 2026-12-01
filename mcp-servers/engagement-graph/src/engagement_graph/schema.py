"""SQLite schema and migration for the engagement graph."""

from __future__ import annotations

SCHEMA_VERSION = 1

SCHEMA_SQL = """\
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS meta (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS assets (
    id          TEXT PRIMARY KEY,
    asset_type  TEXT NOT NULL,  -- host, service, endpoint, credential
    address     TEXT,
    hostname    TEXT,
    platform    TEXT,
    parent_id   TEXT REFERENCES assets(id),
    data        TEXT NOT NULL DEFAULT '{}',  -- JSON blob for type-specific fields
    source      TEXT NOT NULL DEFAULT 'manual',  -- providentia, scan, manual
    created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    updated_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE INDEX IF NOT EXISTS idx_assets_type ON assets(asset_type);
CREATE INDEX IF NOT EXISTS idx_assets_parent ON assets(parent_id);
CREATE INDEX IF NOT EXISTS idx_assets_address ON assets(address);

CREATE TABLE IF NOT EXISTS intents (
    id           TEXT PRIMARY KEY,
    target_id    TEXT REFERENCES assets(id),
    technique    TEXT NOT NULL,
    priority     INTEGER NOT NULL DEFAULT 5,
    status       TEXT NOT NULL DEFAULT 'pending',  -- pending, claimed, done, failed, skipped
    claimed_by   TEXT,
    depends_on   TEXT NOT NULL DEFAULT '[]',  -- JSON array of intent IDs
    opsec        TEXT NOT NULL DEFAULT '{}',  -- JSON blob for OPSEC constraints
    source       TEXT,  -- why this intent was created
    result       TEXT,  -- JSON blob: outcome summary
    created_at   TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    updated_at   TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    claimed_at   TEXT,
    completed_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_intents_status ON intents(status);
CREATE INDEX IF NOT EXISTS idx_intents_target ON intents(target_id);
CREATE INDEX IF NOT EXISTS idx_intents_priority ON intents(priority);
CREATE INDEX IF NOT EXISTS idx_intents_claimed_by ON intents(claimed_by);

CREATE TABLE IF NOT EXISTS findings (
    id          TEXT PRIMARY KEY,
    intent_id   TEXT REFERENCES intents(id),
    asset_id    TEXT REFERENCES assets(id),
    finding_type TEXT NOT NULL,  -- vulnerability, credential, service, config, access
    severity    TEXT NOT NULL DEFAULT 'info',  -- critical, high, medium, low, info
    title       TEXT NOT NULL,
    data        TEXT NOT NULL DEFAULT '{}',  -- JSON blob: evidence, details
    created_at  TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    created_by  TEXT
);

CREATE INDEX IF NOT EXISTS idx_findings_intent ON findings(intent_id);
CREATE INDEX IF NOT EXISTS idx_findings_asset ON findings(asset_id);
CREATE INDEX IF NOT EXISTS idx_findings_type ON findings(finding_type);
CREATE INDEX IF NOT EXISTS idx_findings_severity ON findings(severity);
"""


def init_schema(conn) -> None:
    """Create tables and set schema version."""
    conn.executescript(SCHEMA_SQL)
    conn.execute(
        "INSERT OR REPLACE INTO meta (key, value) VALUES ('schema_version', ?)",
        (str(SCHEMA_VERSION),),
    )
    conn.commit()
