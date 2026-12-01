#!/usr/bin/env bash
# thread-ledger.sh — Persistent T3 thread dispatch ledger.
#
# Logs every t3_thread_launch to durable storage for failover recovery
# and session continuity. Consumed by failover-context.sh (#479).
#
# Usage:
#   thread-ledger.sh log --purpose "..." [--mode M] [--phase P] [--thread-id ID] [--link URL] [--depends-on ID1,ID2]
#   thread-ledger.sh list [--hours N]       (default: 24h)
#   thread-ledger.sh active                 (dispatched/running only)
#   thread-ledger.sh update <threadId> <status> [result-summary]
#   thread-ledger.sh prune [--days N]       (default: 7)
#   thread-ledger.sh brief                  (compact summary for context briefing)
set -euo pipefail

LEDGER_FILE="${THREAD_LEDGER_FILE:-$HOME/.failover-thread-ledger.json}"

ensure_ledger() {
    if [[ ! -f "$LEDGER_FILE" ]]; then
        printf '[]' > "$LEDGER_FILE"
    fi
}

cmd_log() {
    local purpose="" mode="" phase="" thread_id="" link="" depends_on=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --purpose)    purpose="$2"; shift 2 ;;
            --mode)       mode="$2"; shift 2 ;;
            --phase)      phase="$2"; shift 2 ;;
            --thread-id)  thread_id="$2"; shift 2 ;;
            --link)       link="$2"; shift 2 ;;
            --depends-on) depends_on="$2"; shift 2 ;;
            *) echo "Unknown flag: $1" >&2; exit 1 ;;
        esac
    done

    [[ -n "$purpose" ]] || { echo "--purpose required" >&2; exit 1; }

    ensure_ledger

    python3 -I -c '
import json, sys, datetime, warnings
warnings.filterwarnings("ignore", category=DeprecationWarning)

ledger_file = sys.argv[1]
purpose = sys.argv[2]
mode = sys.argv[3]
phase = sys.argv[4]
thread_id = sys.argv[5]
link = sys.argv[6]
depends_on_str = sys.argv[7]

with open(ledger_file, "r") as f:
    ledger = json.load(f)

now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

entry = {
    "threadId": thread_id or None,
    "threadLink": link or None,
    "purpose": purpose,
    "mode": mode or None,
    "phase": phase or None,
    "dispatchedAt": now,
    "status": "dispatched",
    "completedAt": None,
    "result": None,
    "dependsOn": [d.strip() for d in depends_on_str.split(",") if d.strip()] if depends_on_str else [],
}

ledger.append(entry)

with open(ledger_file, "w") as f:
    json.dump(ledger, f, indent=2)

print(json.dumps(entry, indent=2))
' "$LEDGER_FILE" "$purpose" "$mode" "$phase" "$thread_id" "$link" "$depends_on"
}

cmd_list() {
    local hours=24
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --hours) hours="$2"; shift 2 ;;
            *) echo "Unknown flag: $1" >&2; exit 1 ;;
        esac
    done

    ensure_ledger

    python3 -I -c '
import json, sys, datetime, warnings
warnings.filterwarnings("ignore", category=DeprecationWarning)

ledger_file = sys.argv[1]
hours = int(sys.argv[2])

with open(ledger_file, "r") as f:
    ledger = json.load(f)

cutoff = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) - datetime.timedelta(hours=hours)

entries = []
for e in ledger:
    ts = e.get("dispatchedAt", "")
    if ts:
        try:
            dt = datetime.datetime.strptime(ts, "%Y-%m-%dT%H:%M:%SZ")
            if dt >= cutoff:
                entries.append(e)
        except ValueError:
            entries.append(e)

if not entries:
    print("No entries in last %d hours." % hours)
    sys.exit(0)

fmt = "%-20s %-12s %-10s %-50s"
print(fmt % ("DISPATCHED", "STATUS", "MODE", "PURPOSE"))
print("-" * 95)
for e in entries:
    ts = e.get("dispatchedAt", "")[:19].replace("T", " ")
    status = e.get("status", "?")
    mode = e.get("mode", "-") or "-"
    purpose = (e.get("purpose", "") or "")[:50]
    print(fmt % (ts, status, mode, purpose))
' "$LEDGER_FILE" "$hours"
}

cmd_active() {
    ensure_ledger

    python3 -I -c '
import json, sys

with open(sys.argv[1], "r") as f:
    ledger = json.load(f)

active = [e for e in ledger if e.get("status") in ("dispatched", "running")]

if not active:
    print("No active threads.")
    sys.exit(0)

fmt = "%-20s %-12s %-10s %-50s"
print(fmt % ("DISPATCHED", "STATUS", "MODE", "PURPOSE"))
print("-" * 95)
for e in active:
    ts = e.get("dispatchedAt", "")[:19].replace("T", " ")
    status = e.get("status", "?")
    mode = e.get("mode", "-") or "-"
    purpose = (e.get("purpose", "") or "")[:50]
    print(fmt % (ts, status, mode, purpose))
' "$LEDGER_FILE"
}

cmd_update() {
    local thread_id="${1:-}"
    local new_status="${2:-}"
    local result_summary="${3:-}"

    [[ -n "$thread_id" ]] || { echo "Usage: thread-ledger.sh update <threadId> <status> [result]" >&2; exit 1; }
    [[ -n "$new_status" ]] || { echo "Status required (running|completed|failed|cancelled)" >&2; exit 1; }

    ensure_ledger

    python3 -I -c '
import json, sys, datetime, warnings
warnings.filterwarnings("ignore", category=DeprecationWarning)

ledger_file = sys.argv[1]
thread_id = sys.argv[2]
new_status = sys.argv[3]
result_summary = sys.argv[4] if len(sys.argv) > 4 else ""

with open(ledger_file, "r") as f:
    ledger = json.load(f)

updated = False
for e in reversed(ledger):
    tid = e.get("threadId") or ""
    if tid == thread_id or (not tid and thread_id in (e.get("purpose", ""))):
        e["status"] = new_status
        if new_status in ("completed", "failed", "cancelled"):
            e["completedAt"] = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        if result_summary:
            e["result"] = result_summary
        updated = True
        break

if not updated:
    print("Thread %s not found in ledger." % thread_id, file=sys.stderr)
    sys.exit(1)

with open(ledger_file, "w") as f:
    json.dump(ledger, f, indent=2)

print("Updated %s → %s" % (thread_id, new_status))
' "$LEDGER_FILE" "$thread_id" "$new_status" "$result_summary"
}

cmd_prune() {
    local days=7
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --days) days="$2"; shift 2 ;;
            *) echo "Unknown flag: $1" >&2; exit 1 ;;
        esac
    done

    ensure_ledger

    python3 -I -c '
import json, sys, datetime, warnings
warnings.filterwarnings("ignore", category=DeprecationWarning)

ledger_file = sys.argv[1]
days = int(sys.argv[2])

with open(ledger_file, "r") as f:
    ledger = json.load(f)

cutoff = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) - datetime.timedelta(days=days)
before = len(ledger)

kept = []
for e in ledger:
    ts = e.get("dispatchedAt", "")
    if ts:
        try:
            dt = datetime.datetime.strptime(ts, "%Y-%m-%dT%H:%M:%SZ")
            if dt >= cutoff:
                kept.append(e)
                continue
        except ValueError:
            pass
    if e.get("status") in ("dispatched", "running"):
        kept.append(e)

with open(ledger_file, "w") as f:
    json.dump(kept, f, indent=2)

removed = before - len(kept)
print("Pruned %d entries older than %d days. %d remaining." % (removed, days, len(kept)))
' "$LEDGER_FILE" "$days"
}

cmd_brief() {
    ensure_ledger

    python3 -I -c '
import json, sys, datetime, warnings
warnings.filterwarnings("ignore", category=DeprecationWarning)

with open(sys.argv[1], "r") as f:
    ledger = json.load(f)

cutoff = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None) - datetime.timedelta(hours=48)
recent = []
for e in ledger:
    ts = e.get("dispatchedAt", "")
    if ts:
        try:
            dt = datetime.datetime.strptime(ts, "%Y-%m-%dT%H:%M:%SZ")
            if dt >= cutoff:
                recent.append(e)
        except ValueError:
            recent.append(e)

if not recent:
    print("No thread activity in last 48 hours.")
    sys.exit(0)

active = [e for e in recent if e.get("status") in ("dispatched", "running")]
completed = [e for e in recent if e.get("status") == "completed"]
failed = [e for e in recent if e.get("status") == "failed"]

print("## In-Flight Work (Thread Ledger)")
print("Active: %d | Completed: %d | Failed: %d (last 48h)\n" % (len(active), len(completed), len(failed)))

if active:
    print("| Thread | Purpose | Status | Dispatched |")
    print("|--------|---------|--------|------------|")
    for e in active:
        tid = (e.get("threadId") or "-")[:20]
        purpose = (e.get("purpose") or "")[:60]
        status = e.get("status", "?")
        ts = e.get("dispatchedAt", "")[:16].replace("T", " ")
        print("| %s | %s | %s | %s |" % (tid, purpose, status, ts))
    print()

if completed:
    print("Recently completed: %d threads" % len(completed))
    for e in completed[-5:]:
        purpose = (e.get("purpose") or "")[:70]
        result = (e.get("result") or "")[:50]
        line = "- %s" % purpose
        if result:
            line += " → %s" % result
        print(line)
    print()

if failed:
    print("Failed: %d threads" % len(failed))
    for e in failed:
        purpose = (e.get("purpose") or "")[:70]
        result = (e.get("result") or "")[:50]
        print("- %s → %s" % (purpose, result or "unknown"))
' "$LEDGER_FILE"
}

# ── Main dispatcher ──
case "${1:-help}" in
    log)    shift; cmd_log "$@" ;;
    list)   shift; cmd_list "$@" ;;
    active) shift; cmd_active "$@" ;;
    update) shift; cmd_update "$@" ;;
    prune)  shift; cmd_prune "$@" ;;
    brief)  shift; cmd_brief "$@" ;;
    help|-h|--help)
        echo "Usage: thread-ledger.sh <command> [options]"
        echo ""
        echo "Commands:"
        echo "  log       Log a new thread dispatch"
        echo "  list      Show entries (--hours N, default 24)"
        echo "  active    Show dispatched/running threads only"
        echo "  update    Update thread status: update <threadId> <status> [result]"
        echo "  prune     Remove old entries (--days N, default 7)"
        echo "  brief     Compact summary for context briefing"
        ;;
    *)
        echo "Unknown command: $1. Run with 'help' for usage." >&2
        exit 1
        ;;
esac
