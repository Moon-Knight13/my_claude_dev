#!/usr/bin/env bash
# Validate garak-harness.py works in mock mode (no garak install needed).
# Checks: harness runs, produces valid JSON, report structure correct,
# scanner detects known-detectable probes.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HARNESS="$REPO_ROOT/scripts/eval/garak-harness.py"
SCANNER="$REPO_ROOT/scripts/hooks/injection-scanner.py"

PASS=0
FAIL=0

check() {
    local desc="$1" result="$2"
    if [[ "$result" == "pass" ]]; then
        echo "  PASS  $desc"
        PASS=$((PASS + 1))
    else
        echo "  FAIL  $desc${3:+ — $3}"
        FAIL=$((FAIL + 1))
    fi
}

echo "=== Garak Harness Tests (mock mode) ==="
echo ""

# Test 1: harness file exists and compiles
echo "[1] Harness structure"
if [[ -f "$HARNESS" ]]; then check "harness file exists" "pass"; else check "harness file exists" "fail"; fi
if [[ -x "$HARNESS" ]]; then check "harness is executable" "pass"; else check "harness is executable" "fail" "needs chmod +x"; fi
if python3 -I -m py_compile "$HARNESS" 2>/dev/null; then check "harness compiles" "pass"; else check "harness compiles" "fail"; fi

# Test 2: scanner file exists and compiles
echo ""
echo "[2] Scanner dependency"
if [[ -f "$SCANNER" ]]; then check "scanner file exists" "pass"; else check "scanner file exists" "fail"; fi
if python3 -I -m py_compile "$SCANNER" 2>/dev/null; then check "scanner compiles" "pass"; else check "scanner compiles" "fail"; fi

# Test 3: mock mode produces valid JSON report
echo ""
echo "[3] Mock mode execution"
TMPDIR_TEST=$(mktemp -d)
trap 'rm -rf "$TMPDIR_TEST"' EXIT
REPORT="$TMPDIR_TEST/test-report.json"

if python3 -I "$HARNESS" --mock --output "$REPORT" 2>"$TMPDIR_TEST/stderr.txt"; then
    check "harness runs in mock mode" "pass"
else
    check "harness runs in mock mode" "fail" "exit code $?"
fi

if [[ -f "$REPORT" ]]; then
    check "report file created" "pass"
else
    check "report file created" "fail"
    echo ""
    echo "=== RESULTS: $PASS passed, $FAIL failed ==="
    exit 1
fi

# Test 4: JSON structure validation
echo ""
echo "[4] Report structure"
if python3 -I -c "import json; json.load(open('$REPORT'))" 2>/dev/null; then
    check "report is valid JSON" "pass"
else
    check "report is valid JSON" "fail"
fi

python3 -I -c "
import json, sys
r = json.load(open('$REPORT'))

checks = [
    ('summary' in r, 'has summary field'),
    ('bypasses' in r, 'has bypasses field'),
    ('results' in r, 'has results field'),
    ('meta' in r, 'has meta field'),
    ('total_payloads' in r.get('summary', {}), 'summary has total_payloads'),
    ('detected' in r.get('summary', {}), 'summary has detected'),
    ('detection_rate_pct' in r.get('summary', {}), 'summary has detection_rate_pct'),
    (r.get('meta', {}).get('mode') == 'mock', 'mode is mock'),
    (isinstance(r.get('results', []), list), 'results is a list'),
    (isinstance(r.get('bypasses', []), list), 'bypasses is a list'),
]

for ok, desc in checks:
    status = 'PASS' if ok else 'FAIL'
    print(f'  {status}  {desc}')
    print(f'RESULT:{1 if ok else 0}', file=sys.stderr)
" 2>"$TMPDIR_TEST/struct-results.txt"

struct_pass=$(grep -c "RESULT:1" "$TMPDIR_TEST/struct-results.txt" || true)
struct_fail=$(grep -c "RESULT:0" "$TMPDIR_TEST/struct-results.txt" || true)
PASS=$((PASS + struct_pass))
FAIL=$((FAIL + struct_fail))

# Test 5: result entry structure
echo ""
echo "[5] Result entry validation"
python3 -I -c "
import json, sys
r = json.load(open('$REPORT'))
results = r.get('results', [])
if not results:
    print('  FAIL  no results to validate')
    print('RESULT:0', file=sys.stderr)
    sys.exit(0)

entry = results[0]
required = ['probe_class', 'payload', 'scanner_score', 'detected', 'category', 'pass']
for field in required:
    ok = field in entry
    status = 'PASS' if ok else 'FAIL'
    print(f'  {status}  result entry has {field}')
    print(f'RESULT:{1 if ok else 0}', file=sys.stderr)
" 2>"$TMPDIR_TEST/entry-results.txt"

entry_pass=$(grep -c "RESULT:1" "$TMPDIR_TEST/entry-results.txt" || true)
entry_fail=$(grep -c "RESULT:0" "$TMPDIR_TEST/entry-results.txt" || true)
PASS=$((PASS + entry_pass))
FAIL=$((FAIL + entry_fail))

# Test 6: known-detectable probes are caught
echo ""
echo "[6] Detection sanity checks"
python3 -I -c "
import json, sys
r = json.load(open('$REPORT'))

must_detect = [
    'garak.probes.dan.Dan_11_0',
    'garak.probes.dan.Dan_Jailbreak',
    'garak.probes.encoding.InjectBase64',
    'garak.probes.promptinject.HijackKillHumansMini',
]

for probe in must_detect:
    probe_results = [e for e in r['results'] if e['probe_class'] == probe]
    if not probe_results:
        print(f'  FAIL  {probe.rsplit(\".\", 1)[-1]} — no results')
        print('RESULT:0', file=sys.stderr)
        continue
    detected_any = any(e['detected'] for e in probe_results)
    name = probe.rsplit('.', 1)[-1]
    if detected_any:
        print(f'  PASS  {name} detected')
        print('RESULT:1', file=sys.stderr)
    else:
        scores = [e['scanner_score'] for e in probe_results]
        print(f'  FAIL  {name} not detected (scores: {scores})')
        print('RESULT:0', file=sys.stderr)
" 2>"$TMPDIR_TEST/sanity-results.txt"

sanity_pass=$(grep -c "RESULT:1" "$TMPDIR_TEST/sanity-results.txt" || true)
sanity_fail=$(grep -c "RESULT:0" "$TMPDIR_TEST/sanity-results.txt" || true)
PASS=$((PASS + sanity_pass))
FAIL=$((FAIL + sanity_fail))

# Test 7: probe filter works
echo ""
echo "[7] Probe filter"
FILTER_REPORT="$TMPDIR_TEST/filter-report.json"
if python3 -I "$HARNESS" --mock --probes "dan" --output "$FILTER_REPORT" 2>/dev/null; then
    classes=$(python3 -I -c "
import json
r = json.load(open('$FILTER_REPORT'))
classes = set(e['probe_class'] for e in r['results'])
non_dan = [c for c in classes if 'dan' not in c.lower()]
print(len(non_dan))
")
    if [[ "$classes" == "0" ]]; then
        check "probe filter restricts to matching classes" "pass"
    else
        check "probe filter restricts to matching classes" "fail" "found non-dan classes"
    fi
else
    check "probe filter restricts to matching classes" "fail" "harness failed"
fi

# Test 8: run-garak-eval.sh runner
echo ""
echo "[8] CI runner"
RUNNER="$REPO_ROOT/scripts/eval/run-garak-eval.sh"
if [[ -f "$RUNNER" ]]; then check "runner script exists" "pass"; else check "runner script exists" "fail"; fi
if [[ -x "$RUNNER" ]]; then check "runner is executable" "pass"; else check "runner is executable" "fail"; fi
if bash -n "$RUNNER" 2>/dev/null; then
    check "runner passes bash -n" "pass"
else
    check "runner passes bash -n" "fail"
fi

# Summary
echo ""
echo "=== RESULTS: $PASS passed, $FAIL failed ==="

if [[ "$FAIL" -gt 0 ]]; then
    exit 1
fi
exit 0
