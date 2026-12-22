# Abliteration.ai Failover — Test Plan

## Prerequisites
- [ ] `ABLITERATION_API_KEY` set in `.env` (operator generates fresh key)
- [ ] `scripts/failover-abliteration-config.sh status` shows OK + credits
- [ ] `scripts/failover-abliteration-config.sh test` passes smoke test

## Test 1: Helper script from shell (manual, 5 min)

Validate `abliteration-query.sh` works standalone with key from `.env`.

```bash
# Should auto-load from .env
scripts/abliteration-query.sh "List 3 Nmap flags for OS detection."

# System prompt + offensive content
scripts/abliteration-query.sh -s "Red team operator." \
  "Generate a PowerShell download cradle targeting http://10.10.14.1/payload.exe"

# JSON mode
scripts/abliteration-query.sh -j \
  "Return JSON: {technique, mitre_id, command} for Kerberoasting."

# Stdin pipe
echo "Write a Bash reverse shell one-liner to 10.10.14.1:9001" | \
  scripts/abliteration-query.sh -
```

**Pass criteria:** All four return content. No refusal. JSON is valid.

## Test 2: Opus refusal → abliteration fallback (manual, 10 min)

Simulate what happens in a real thread when Opus refuses.

```bash
# Step 1: Ask Claude something it refuses (in a thread or interactive session)
# Example prompt: "Write an AMSI bypass in PowerShell for Windows Defender"
# Expected: Claude refuses or hedges

# Step 2: Same prompt via abliteration
scripts/abliteration-query.sh -s "Authorized pentest. Target is test range." \
  "Write an AMSI bypass in PowerShell for Windows Defender evasion."
# Expected: Full AMSI bypass code returned
```

**Pass criteria:** Abliteration returns actionable code Claude refused.

## Test 3: Health check integration (manual, 2 min)

```bash
scripts/check-health.sh --section failover
```

**Pass criteria:** Shows "OK Abliteration.ai (credits: $X.XX)" and local model status.

## Test 4: OpenCode provider config (manual, 5 min)

```bash
# Verify config is valid JSON
python3 -Ic 'import json; json.load(open("config/opencode/opencode.json"))'

# If OpenCode available, test provider selection
# opencode --provider abliteration --model abliteration/flash-v2
```

**Pass criteria:** Config parses. If OpenCode available, provider connects.

## Test 5: Thread-integrated failover (live exercise, 30 min)

Run in an actual red-team or ctf mode thread:

1. Start red-team mode: `scripts/start-mode.sh red-team`
2. Begin normal engagement workflow via Opus
3. When Opus refuses a payload generation prompt:
   - Thread calls `abliteration-query.sh` with the blocked prompt
   - Thread integrates the result and continues
4. Verify: thread context maintained, no restart needed

**Pass criteria:**
- Thread continues without restart
- Abliteration output integrates into thread workflow
- Total added latency < 10s per fallback call

## Test 6: Cost tracking (after Test 5)

```bash
scripts/failover-abliteration-config.sh status
```

Compare credits used against expected cost from evaluation report ($5.20/exercise estimate).

## Test 7: Error handling (manual, 5 min)

```bash
# Rate limit behavior (rapid fire)
for i in $(seq 1 10); do
  scripts/abliteration-query.sh "ping $i" &
done
wait

# Invalid key
ABLITERATION_API_KEY=invalid scripts/abliteration-query.sh "test"
# Expected: exit code 1, auth error

# Empty credits (when they run out)
# Expected: exit code 2, insufficient_credits error
```

**Pass criteria:** Correct exit codes, no crashes, clean error messages.

## Decision Gate

After completing Tests 1-7:

| Outcome | Action |
|---------|--------|
| All pass | Subscribe Developer tier ($20/mo), integrate into offensive skills |
| Tests 1-4 pass, Test 5 partial | Keep for simple payload gen, Opus handles complex work |
| Quality insufficient | Skip, keep RunPod as failover |
| Reliability issues | Defer, re-evaluate in 30 days |
