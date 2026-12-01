"""MCP server entry point for engagement-graph."""

from __future__ import annotations

import json
import logging
import sys
from typing import Any

try:
    from mcp.server.mcpserver import MCPServer as FastMCP
except ImportError:
    from mcp.server import FastMCP

from engagement_graph.store import EngagementStore

logger = logging.getLogger("engagement_graph")

mcp = FastMCP(
    "engagement-graph-mcp",
    instructions=(
        "Coordination store for multi-threaded engagements. "
        "graph_init creates an engagement, graph_plan writes intents, "
        "graph_claim atomically assigns work to a thread, "
        "graph_write records findings, graph_read queries state, "
        "graph_close archives the engagement."
    ),
)

_stores: dict[str, EngagementStore] = {}


def _get_store(engagement_id: str) -> EngagementStore:
    if engagement_id not in _stores:
        _stores[engagement_id] = EngagementStore(engagement_id)
    return _stores[engagement_id]


def _dump(obj: Any) -> str:
    return json.dumps(obj, indent=2, default=str)


@mcp.tool()
async def graph_init(
    engagement_id: str,
    targets: str = "[]",
    scope: str = "{}",
) -> str:
    """Create engagement DB and seed from target list.

    Args:
        engagement_id: Unique engagement identifier
        targets: JSON array of target objects with fields: id, address/ip, hostname, platform, source
        scope: JSON object defining engagement scope boundaries
    """
    store = _get_store(engagement_id)
    result = store.init(
        scope=json.loads(scope),
        targets=json.loads(targets),
    )
    return _dump(result)


@mcp.tool()
async def graph_plan(
    engagement_id: str,
    intents: str,
) -> str:
    """Write structured intents from pre-flight decomposition.

    Each intent represents a unit of work a thread can claim and execute.

    Args:
        engagement_id: Engagement to add intents to
        intents: JSON array of intent objects with fields: target_id, technique (required),
                 priority (1=highest), depends_on (array of intent IDs), opsec (constraints object),
                 source (why this intent was created)
    """
    store = _get_store(engagement_id)
    result = store.plan(json.loads(intents))
    return _dump({"intents_created": len(result), "intents": result})


@mcp.tool()
async def graph_claim(
    engagement_id: str,
    worker_id: str,
) -> str:
    """Atomically claim next unclaimed intent for calling thread.

    Uses BEGIN IMMEDIATE transaction for serialized access.
    Returns null when no work is available. Respects intent dependencies —
    an intent is only claimable when all its dependencies are done or skipped.

    Args:
        engagement_id: Engagement to claim from
        worker_id: Unique identifier for the claiming thread/worker
    """
    store = _get_store(engagement_id)
    result = store.claim(worker_id)
    if result is None:
        return _dump({"claimed": False, "reason": "no_available_intents"})
    return _dump({"claimed": True, **result})


@mcp.tool()
async def graph_write(
    engagement_id: str,
    intent_id: str,
    finding_type: str,
    title: str,
    severity: str = "info",
    asset_id: str = "",
    data: str = "{}",
    worker_id: str = "",
    intent_status: str = "done",
    new_asset: str = "",
) -> str:
    """Write finding from intent execution. Updates intent status and emits replan notification.

    Can optionally create a new asset in the same call (discovered host/service/endpoint).

    Args:
        engagement_id: Engagement to write to
        intent_id: Intent that produced this finding
        finding_type: Type: vulnerability, credential, service, config, access
        title: Short finding title
        severity: critical, high, medium, low, info
        asset_id: Existing asset this finding relates to (optional)
        data: JSON object with finding evidence and details
        worker_id: Thread that produced this finding
        intent_status: Set intent to: done, failed (default: done)
        new_asset: JSON object to create a new asset: {asset_type, address, hostname, platform, parent_id, data}
    """
    store = _get_store(engagement_id)

    created_asset = None
    target_asset_id = asset_id or None
    if new_asset:
        asset_data = json.loads(new_asset)
        created_asset = store.write_asset(**asset_data)
        if not target_asset_id:
            target_asset_id = created_asset["asset_id"]

    result = store.write_finding(
        intent_id=intent_id,
        finding_type=finding_type,
        title=title,
        severity=severity,
        asset_id=target_asset_id,
        data=json.loads(data),
        worker_id=worker_id or None,
        intent_status=intent_status,
    )

    if created_asset:
        result["new_asset"] = created_asset

    return _dump(result)


@mcp.tool()
async def graph_read(
    engagement_id: str,
    query_type: str = "status",
    asset_id: str = "",
    intent_id: str = "",
    finding_type: str = "",
    status: str = "",
) -> str:
    """Query engagement graph state.

    Args:
        engagement_id: Engagement to query
        query_type: One of: status (overview), assets (list/detail), intents (list by status),
                    findings (list by asset/type), available_work (claimable intents),
                    intent_detail (single intent with findings)
        asset_id: Filter findings by asset, or get single asset detail
        intent_id: Get detail for specific intent (with query_type=intent_detail)
        finding_type: Filter findings by type
        status: Filter intents by status (pending, claimed, done, failed)
    """
    store = _get_store(engagement_id)
    result = store.read(
        query_type=query_type,
        asset_id=asset_id or None,
        intent_id=intent_id or None,
        finding_type=finding_type or None,
        status=status or None,
    )
    return _dump(result)


@mcp.tool()
async def graph_close(engagement_id: str) -> str:
    """Archive engagement. Produces markdown summary suitable for Obsidian.

    Moves DB to archive directory. Returns summary markdown for creating
    an Obsidian engagement close note.

    Args:
        engagement_id: Engagement to close and archive
    """
    store = _get_store(engagement_id)
    result = store.close()
    _stores.pop(engagement_id, None)
    return _dump(result)


def main() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(name)s %(levelname)s %(message)s",
        stream=sys.stderr,
    )
    mcp.run(transport="stdio")


if __name__ == "__main__":
    main()
