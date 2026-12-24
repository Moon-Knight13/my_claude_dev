#!/usr/bin/env bash
# test-integration.sh — integration tests for technique-tracker + engagement-worker wiring.
# Tests: skill references, ID map validity, tracker_log with mock data.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TRACKER_LIB="$REPO_ROOT/scripts/lib/technique-tracker.sh"
ID_MAP_LIB="$REPO_ROOT/scripts/lib/technique-id-map.sh"
SKILL_FILE="$REPO_ROOT/.claude/skills/engagement-worker/SKILL.md"

PASS=0
FAIL=0
TOTAL=0

_test() {
    local name="$1"
    TOTAL=$((TOTAL + 1))
    echo -n "  [$TOTAL] $name ... "
}

_pass() {
    PASS=$((PASS + 1))
    echo "PASS"
}

_fail() {
    FAIL=$((FAIL + 1))
    echo "FAIL: $1"
}

# --- Skill reference tests ---

_test "SKILL.md references technique-tracker.sh"
if grep -q "technique-tracker.sh" "$SKILL_FILE"; then
    _pass
else
    _fail "no reference to technique-tracker.sh in SKILL.md"
fi

_test "SKILL.md references technique-id-map.sh"
if grep -q "technique-id-map.sh" "$SKILL_FILE"; then
    _pass
else
    _fail "no reference to technique-id-map.sh in SKILL.md"
fi

_test "SKILL.md references tracker_log"
if grep -q "tracker_log" "$SKILL_FILE"; then
    _pass
else
    _fail "no reference to tracker_log in SKILL.md"
fi

_test "SKILL.md references tracker_report"
if grep -q "tracker_report" "$SKILL_FILE"; then
    _pass
else
    _fail "no reference to tracker_report in SKILL.md"
fi

_test "SKILL.md references engagement-id pass-through"
if grep -q "engagement.id\|engagement_id\|engagement-id" "$SKILL_FILE"; then
    _pass
else
    _fail "no engagement-id reference in SKILL.md"
fi

# --- Technique ID map tests ---

_test "technique-id-map.sh exists and is executable"
if [ -x "$ID_MAP_LIB" ]; then
    _pass
else
    _fail "not executable or missing"
fi

_test "technique-id-map.sh validate passes"
if bash "$ID_MAP_LIB" validate >/dev/null 2>&1; then
    _pass
else
    _fail "validation failed"
fi

_test "MITRE IDs match T####[.###] format"
# shellcheck source=../../scripts/lib/technique-id-map.sh
source "$ID_MAP_LIB"
tid_errors=0
tid_regex='^T[0-9]{4}(\.[0-9]{3})?$'
for action in "${!TECHNIQUE_ID_MAP[@]}"; do
    tid="${TECHNIQUE_ID_MAP[$action]}"
    if ! [[ "$tid" =~ $tid_regex ]]; then
        tid_errors=$((tid_errors + 1))
    fi
done
if [ "$tid_errors" -eq 0 ]; then
    _pass
else
    _fail "$tid_errors invalid IDs"
fi

_test "At least 15 technique mappings exist"
count="${#TECHNIQUE_ID_MAP[@]}"
if [ "$count" -ge 15 ]; then
    _pass
else
    _fail "only $count mappings (need 15+)"
fi

_test "Reverse name map covers all IDs"
missing=0
for action in "${!TECHNIQUE_ID_MAP[@]}"; do
    tid="${TECHNIQUE_ID_MAP[$action]}"
    if [ -z "${TECHNIQUE_NAME_MAP[$tid]:-}" ]; then
        missing=$((missing + 1))
    fi
done
if [ "$missing" -eq 0 ]; then
    _pass
else
    _fail "$missing IDs lack name mapping"
fi

_test "lookup returns correct ID for ssh_login"
result=$(technique_id_lookup "ssh_login")
if [ "$result" = "T1021.004" ]; then
    _pass
else
    _fail "got '$result', expected T1021.004"
fi

_test "lookup returns empty for unknown action"
result=$(technique_id_lookup "nonexistent_action")
if [ -z "$result" ]; then
    _pass
else
    _fail "expected empty, got '$result'"
fi

_test "name lookup returns name for T1190"
result=$(technique_name_lookup "T1190")
if [ "$result" = "Exploit Public-Facing Application" ]; then
    _pass
else
    _fail "got '$result'"
fi

# --- Coverage: map covers all engagement skill categories ---

_test "recon techniques mapped"
recon_found=0
for action in nmap_scan dns_enum service_enum; do
    [ -n "${TECHNIQUE_ID_MAP[$action]:-}" ] && recon_found=$((recon_found + 1))
done
if [ "$recon_found" -ge 2 ]; then _pass; else _fail "only $recon_found recon mappings"; fi

_test "initial-access techniques mapped"
ia_found=0
for action in web_exploit ssh_login default_creds; do
    [ -n "${TECHNIQUE_ID_MAP[$action]:-}" ] && ia_found=$((ia_found + 1))
done
if [ "$ia_found" -ge 2 ]; then _pass; else _fail "only $ia_found"; fi

_test "cred-harvest techniques mapped"
ch_found=0
for action in cred_spray cred_dump_lsass hashdump; do
    [ -n "${TECHNIQUE_ID_MAP[$action]:-}" ] && ch_found=$((ch_found + 1))
done
if [ "$ch_found" -ge 2 ]; then _pass; else _fail "only $ch_found"; fi

_test "lateral-move techniques mapped"
lm_found=0
for action in psexec wmiexec ssh_lateral; do
    [ -n "${TECHNIQUE_ID_MAP[$action]:-}" ] && lm_found=$((lm_found + 1))
done
if [ "$lm_found" -ge 2 ]; then _pass; else _fail "only $lm_found"; fi

_test "persist-swarm techniques mapped"
ps_found=0
for action in persist_beacon persist_service persist_cron; do
    [ -n "${TECHNIQUE_ID_MAP[$action]:-}" ] && ps_found=$((ps_found + 1))
done
if [ "$ps_found" -ge 2 ]; then _pass; else _fail "only $ps_found"; fi

_test "discovery techniques mapped"
disc_found=0
for action in host_enum network_enum process_enum; do
    [ -n "${TECHNIQUE_ID_MAP[$action]:-}" ] && disc_found=$((disc_found + 1))
done
if [ "$disc_found" -ge 2 ]; then _pass; else _fail "only $disc_found"; fi

# --- Tracker log integration tests ---

_test "tracker_log produces valid JSONL with mock data"
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
export TRACKER_DATA_DIR="$tmpdir"
export TRACKER_STORE="$tmpdir/outcomes.jsonl"
# shellcheck source=../../scripts/lib/technique-tracker.sh
source "$TRACKER_LIB"

record=$(tracker_log \
    --technique-id "T1190" \
    --technique-name "Exploit Public-Facing Application" \
    --target-host "[RANGE-IP]" \
    --target-os "linux" \
    --outcome "success" \
    --engagement-id "ENG-TEST-001" \
    --context "integration test" \
    --time 45 2>&1) || true

if echo "$record" | jq -e '.technique_id == "T1190"' >/dev/null 2>&1; then
    _pass
else
    _fail "invalid JSON or wrong technique_id"
fi

_test "tracker_log record appears in store"
if [ -f "$TRACKER_STORE" ] && jq -e '.technique_id' "$TRACKER_STORE" >/dev/null 2>&1; then
    _pass
else
    _fail "record not in store"
fi

_test "tracker_log engagement-id round-trips"
stored_eid=$(jq -r '.engagement_id' "$TRACKER_STORE" 2>/dev/null | head -1)
if [ "$stored_eid" = "ENG-TEST-001" ]; then
    _pass
else
    _fail "got '$stored_eid'"
fi

_test "tracker_log with mapped technique works end-to-end"
tid=$(technique_id_lookup "cred_spray")
tname=$(technique_name_lookup "$tid")
record2=$(tracker_log \
    --technique-id "$tid" \
    --technique-name "$tname" \
    --target-host "[RANGE-IP]" \
    --target-os "windows" \
    --outcome "partial" \
    --engagement-id "ENG-TEST-001" \
    --time 120 2>&1) || true

if echo "$record2" | jq -e '.technique_id == "T1110.003"' >/dev/null 2>&1; then
    _pass
else
    _fail "mapped technique log failed"
fi

_test "tracker_report runs against test data"
report_out=$(tracker_report --engagement-id "ENG-TEST-001" 2>&1) || true
if echo "$report_out" | grep -q "T1190"; then
    _pass
else
    _fail "report missing T1190"
fi

_test "tracker_query filters by engagement-id"
query_count=$(tracker_query --engagement-id "ENG-TEST-001" | wc -l)
if [ "$query_count" -eq 2 ]; then
    _pass
else
    _fail "expected 2 records, got $query_count"
fi

# --- Summary ---

echo ""
echo "=== Integration Tests: $PASS/$TOTAL passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
