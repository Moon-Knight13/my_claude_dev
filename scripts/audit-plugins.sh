#!/usr/bin/env bash
# Plugin audit — validate harness skills, hooks, modes, and MCP servers.
# Runs offline. No external API calls, no secrets needed.
# Exit 0 = all checks pass, exit 1 = findings reported.
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
SKILLS_DIR="$PROJECT_DIR/.claude/skills"
MODES_DIR="$PROJECT_DIR/.claude/modes"
HOOKS_DIR_SCRIPTS="$PROJECT_DIR/scripts/hooks"
HOOKS_DIR_CLAUDE="$PROJECT_DIR/.claude/hooks"
MCP_DIR="$PROJECT_DIR/mcp-servers"
SETTINGS="$PROJECT_DIR/.claude/settings.json"

FINDINGS=0
WARNINGS=0

fail() { echo "FAIL: $1"; FINDINGS=$((FINDINGS + 1)); }
warn() { echo "WARN: $1"; WARNINGS=$((WARNINGS + 1)); }
ok()   { echo "  OK: $1"; }

# --- Valid modes list (from directory names, excluding routing config) ---
VALID_MODES=()
for d in "$MODES_DIR"/*/; do
    [[ -d "$d" ]] && VALID_MODES+=("$(basename "$d")")
done

is_valid_mode() {
    local m="$1"
    for vm in "${VALID_MODES[@]}"; do
        [[ "$vm" == "$m" ]] && return 0
    done
    return 1
}

echo "=== Plugin Audit ==="
echo "Project: $PROJECT_DIR"
echo "Modes found: ${#VALID_MODES[@]}"
echo ""

# ============================================================
# 1. SKILL VALIDATION
# ============================================================
echo "--- Skills ---"
skill_count=0
for skill_dir in "$SKILLS_DIR"/*/; do
    [[ -d "$skill_dir" ]] || continue
    skill_name="$(basename "$skill_dir")"
    skill_file="$skill_dir/SKILL.md"
    skill_count=$((skill_count + 1))

    if [[ ! -f "$skill_file" ]]; then
        fail "Skill '$skill_name' missing SKILL.md"
        continue
    fi

    if [[ ! -s "$skill_file" ]]; then
        fail "Skill '$skill_name' has empty SKILL.md"
        continue
    fi

    # Check frontmatter exists
    first_line="$(head -1 "$skill_file")"
    if [[ "$first_line" != "---" ]]; then
        fail "Skill '$skill_name' missing YAML frontmatter (no leading ---)"
        continue
    fi

    # Extract frontmatter block
    frontmatter="$(sed -n '1,/^---$/{ /^---$/d; p; }' "$skill_file" | tail -n +1)"
    if [[ -z "$frontmatter" ]]; then
        # Try again: frontmatter between first and second ---
        frontmatter="$(awk '/^---$/{n++; next} n==1{print} n>=2{exit}' "$skill_file")"
    fi

    # Check required fields
    if ! echo "$frontmatter" | grep -q '^name:'; then
        fail "Skill '$skill_name' frontmatter missing 'name' field"
    fi
    if ! echo "$frontmatter" | grep -q '^description:'; then
        fail "Skill '$skill_name' frontmatter missing 'description' field"
    fi

    # Validate name matches directory
    declared_name="$(echo "$frontmatter" | grep '^name:' | sed 's/^name: *//' | tr -d '"' | tr -d "'")"
    if [[ -n "$declared_name" && "$declared_name" != "$skill_name" ]]; then
        fail "Skill '$skill_name' name mismatch: frontmatter says '$declared_name'"
    fi

    # Validate modes reference valid mode directories
    modes_line="$(echo "$frontmatter" | grep '^modes:' || true)"
    if [[ -n "$modes_line" ]]; then
        # Parse YAML list: modes: [red-team, purple, ctf]
        modes_raw="$(echo "$modes_line" | sed 's/^modes: *\[//; s/\] *$//' | tr ',' '\n' | sed 's/^ *//; s/ *$//')"
        while IFS= read -r mode; do
            [[ -z "$mode" ]] && continue
            if ! is_valid_mode "$mode"; then
                fail "Skill '$skill_name' references non-existent mode: '$mode'"
            fi
        done <<< "$modes_raw"
    fi

    # Check for hardcoded secrets patterns
    if grep -qiE '(password|token|api.?key|secret)\s*[:=]\s*["\x27][^"\x27]{8,}' "$skill_file" 2>/dev/null; then
        fail "Skill '$skill_name' may contain hardcoded secrets"
    fi

    # Check for IP address patterns that could be range identifiers
    if grep -qoE '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' "$skill_file" 2>/dev/null; then
        # Exclude common safe IPs
        suspicious_ips="$(grep -oE '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' "$skill_file" | grep -vE '^(127\.0\.0\.[0-9]+|0\.0\.0\.0|192\.168\.[0-9]+\.[0-9]+|10\.0\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+|255\.[0-9.]+|169\.254\.[0-9]+\.[0-9]+)$' || true)"
        if [[ -n "$suspicious_ips" ]]; then
            warn "Skill '$skill_name' contains IP addresses (verify not range identifiers): $(echo "$suspicious_ips" | head -3 | tr '\n' ' ')"
        fi
    fi

    ok "Skill '$skill_name'"
done
echo "Skills audited: $skill_count"
echo ""

# ============================================================
# 2. HOOK VALIDATION
# ============================================================
echo "--- Hooks ---"
hook_count=0

validate_hook() {
    local hook_path="$1"
    local hook_name
    hook_name="$(basename "$hook_path")"
    hook_count=$((hook_count + 1))

    if [[ ! -f "$hook_path" ]]; then
        fail "Hook script missing: $hook_path"
        return
    fi

    if [[ ! -x "$hook_path" ]]; then
        fail "Hook '$hook_name' not executable: $hook_path"
    fi

    if [[ ! -s "$hook_path" ]]; then
        fail "Hook '$hook_name' is empty: $hook_path"
        return
    fi

    # Check shebang
    shebang="$(head -1 "$hook_path")"
    if [[ "$shebang" != "#!/usr/bin/env bash" && "$shebang" != "#!/bin/bash" && "$shebang" != "#!/usr/bin/env sh" && "$shebang" != "#!/bin/sh" ]]; then
        warn "Hook '$hook_name' has non-standard shebang: $shebang"
    fi

    # Check for set -e or set -euo pipefail (error handling)
    # Logging-only hooks that always exit 0 are exempt (they must never block)
    if ! grep -q 'set -e' "$hook_path" 2>/dev/null; then
        if grep -q 'exit 0' "$hook_path" 2>/dev/null && grep -qE '(logging only|never blocks)' "$hook_path" 2>/dev/null; then
            :  # intentionally permissive — logging hook
        else
            warn "Hook '$hook_name' missing 'set -e' (no error handling)"
        fi
    fi

    # Check for hardcoded secrets
    if grep -qiE '(password|token|api.?key|secret)\s*[:=]\s*["\x27][^"\x27]{8,}' "$hook_path" 2>/dev/null; then
        fail "Hook '$hook_name' may contain hardcoded secrets"
    fi

    # Check for hardcoded hostnames that could be range-specific
    if grep -qE '\b[a-z]+-[a-z]+-[a-z]+\.cr[0-9]+\.' "$hook_path" 2>/dev/null; then
        fail "Hook '$hook_name' contains potential range hostname"
    fi

    ok "Hook '$hook_name'"
}

# Validate hooks in scripts/hooks/
for hook in "$HOOKS_DIR_SCRIPTS"/*.sh; do
    [[ -f "$hook" ]] && validate_hook "$hook"
done

# Validate hooks in .claude/hooks/
for hook in "$HOOKS_DIR_CLAUDE"/*.sh; do
    [[ -f "$hook" ]] && validate_hook "$hook"
done

echo "Hooks audited: $hook_count"
echo ""

# ============================================================
# 3. SETTINGS CROSS-REFERENCE — hooks in settings exist on disk
# ============================================================
echo "--- Settings Cross-Reference ---"

if [[ ! -f "$SETTINGS" ]]; then
    fail "Settings file missing: $SETTINGS"
else
    # Extract all hook command paths from settings.json
    hook_paths="$(grep -oE '"command":\s*"[^"]*"' "$SETTINGS" | sed 's/"command":\s*"//; s/"$//' | sed "s|\\\$CLAUDE_PROJECT_DIR|$PROJECT_DIR|g")"

    while IFS= read -r hp; do
        [[ -z "$hp" ]] && continue
        # Handle CTP_AUTO_APPROVE_READONLY=1 prefix
        # Strip leading ENV_VAR=value prefix if present
        if [[ "$hp" =~ ^[A-Z_]+=[^\ ]+\ (.+)$ ]]; then
            actual_path="${BASH_REMATCH[1]}"
        else
            actual_path="$hp"
        fi
        if [[ ! -f "$actual_path" ]]; then
            fail "Settings references missing hook: $actual_path"
        else
            ok "Hook exists: $(basename "$actual_path")"
        fi
    done <<< "$hook_paths"
fi
echo ""

# ============================================================
# 4. MODE VALIDATION
# ============================================================
echo "--- Modes ---"
mode_count=0
REQUIRED_MODE_FILES=("system-prompt.md" "settings.json")

for mode_dir in "$MODES_DIR"/*/; do
    [[ -d "$mode_dir" ]] || continue
    mode_name="$(basename "$mode_dir")"
    mode_count=$((mode_count + 1))

    for req_file in "${REQUIRED_MODE_FILES[@]}"; do
        if [[ ! -f "$mode_dir/$req_file" ]]; then
            fail "Mode '$mode_name' missing required file: $req_file"
        elif [[ ! -s "$mode_dir/$req_file" ]]; then
            fail "Mode '$mode_name' has empty $req_file"
        fi
    done

    # tool-policy.yaml recommended but not required (offensive-base uses shared-rules.md)
    if [[ ! -f "$mode_dir/tool-policy.yaml" && ! -f "$mode_dir/shared-rules.md" ]]; then
        warn "Mode '$mode_name' has neither tool-policy.yaml nor shared-rules.md"
    fi

    # Check system-prompt references skills that exist
    sys_prompt="$mode_dir/system-prompt.md"
    if [[ -f "$sys_prompt" ]]; then
        # Look for skill references like /skill-name or `skill-name` skill
        referenced_skills="$(grep -oE '/[a-z][-a-z0-9]+' "$sys_prompt" | sed 's|^/||' | sort -u || true)"
        for ref_skill in $referenced_skills; do
            if [[ -d "$SKILLS_DIR/$ref_skill" ]]; then
                :  # exists
            elif [[ "$ref_skill" =~ ^(mode|help|clear|config|fast|init|loop|schedule|artifacts|bug|cost|doctor|listen|login|logout|mcp|permissions|review|status|terminal|vim|compact|log) ]]; then
                :  # built-in command, not a skill
            fi
        done
    fi

    # Validate settings.json is valid JSON
    if [[ -f "$mode_dir/settings.json" ]]; then
        if ! python3 -c "import json; json.load(open('$mode_dir/settings.json'))" 2>/dev/null; then
            fail "Mode '$mode_name' has invalid JSON in settings.json"
        fi
    fi

    # Validate tool-policy.yaml basic structure
    if [[ -f "$mode_dir/tool-policy.yaml" ]]; then
        if ! grep -q '^deny:' "$mode_dir/tool-policy.yaml"; then
            warn "Mode '$mode_name' tool-policy.yaml missing 'deny:' key"
        fi
    fi

    # Check for hardcoded secrets in system prompt
    if [[ -f "$sys_prompt" ]]; then
        if grep -qiE '(password|token|api.?key|secret)\s*[:=]\s*["\x27][^"\x27]{8,}' "$sys_prompt" 2>/dev/null; then
            fail "Mode '$mode_name' system prompt may contain hardcoded secrets"
        fi
    fi

    ok "Mode '$mode_name'"
done
echo "Modes audited: $mode_count"
echo ""

# ============================================================
# 5. MCP SERVER VALIDATION
# ============================================================
echo "--- MCP Servers ---"
mcp_count=0

for mcp_dir in "$MCP_DIR"/*/; do
    [[ -d "$mcp_dir" ]] || continue
    mcp_name="$(basename "$mcp_dir")"
    mcp_count=$((mcp_count + 1))

    # Must have at least one metadata file
    has_metadata=false
    for meta in "package.json" "pyproject.toml" "requirements.txt" "README.md"; do
        [[ -f "$mcp_dir/$meta" ]] && has_metadata=true && break
    done
    if [[ "$has_metadata" == "false" ]]; then
        fail "MCP server '$mcp_name' has no metadata file (package.json, pyproject.toml, or README.md)"
    fi

    # Check for .env.example if the server likely needs env vars
    if grep -rlq 'os.environ\|process.env\|getenv\|load_dotenv' "$mcp_dir" 2>/dev/null; then
        if [[ ! -f "$mcp_dir/.env.example" ]]; then
            warn "MCP server '$mcp_name' reads env vars but has no .env.example"
        fi
    fi

    # Ensure no .env committed (only .env.example)
    if [[ -f "$mcp_dir/.env" ]]; then
        fail "MCP server '$mcp_name' has committed .env file (secrets risk)"
    fi

    # Check for test files
    has_tests=false
    if find "$mcp_dir" -name 'test_*.py' -o -name '*_test.py' -o -name '*.test.js' -o -name '*.test.ts' -o -name 'smoke_test.py' | grep -q .; then
        has_tests=true
    fi
    if [[ "$has_tests" == "false" ]]; then
        warn "MCP server '$mcp_name' has no test files"
    fi

    ok "MCP server '$mcp_name'"
done
echo "MCP servers audited: $mcp_count"
echo ""

# ============================================================
# 6. CROSS-REFERENCE: skills <-> modes consistency
# ============================================================
echo "--- Cross-Reference: Skill-Mode Consistency ---"

for skill_dir in "$SKILLS_DIR"/*/; do
    [[ -d "$skill_dir" ]] || continue
    skill_name="$(basename "$skill_dir")"
    skill_file="$skill_dir/SKILL.md"
    [[ -f "$skill_file" ]] || continue

    frontmatter="$(awk '/^---$/{n++; next} n==1{print} n>=2{exit}' "$skill_file")"
    modes_line="$(echo "$frontmatter" | grep '^modes:' || true)"
    [[ -z "$modes_line" ]] && continue

    modes_raw="$(echo "$modes_line" | sed 's/^modes: *\[//; s/\] *$//' | tr ',' '\n' | sed 's/^ *//; s/ *$//')"
    while IFS= read -r mode; do
        [[ -z "$mode" ]] && continue

        # Check if mode's tool-policy blocks any MCP that skill might need
        policy_file="$MODES_DIR/$mode/tool-policy.yaml"
        if [[ ! -f "$policy_file" ]]; then
            continue
        fi

        # Skills that invoke tuoni MCP tools need tuoni-mcp not denied
        # Match tool call patterns (mcp__tuoni, tuoni_*), not prose mentions
        if grep -qE 'mcp__tuoni|tuoni_agent|tuoni_command|tuoni_listener|tuoni_payload' "$skill_file" 2>/dev/null; then
            if grep -q 'mcp__tuoni-mcp__' "$policy_file" 2>/dev/null; then
                warn "Skill '$skill_name' calls tuoni-mcp tools but mode '$mode' denies tuoni-mcp"
            fi
        fi

        # Skills that invoke range-intel MCP tools need range-intel not denied
        if grep -qE 'mcp__range-intel|range_intel_' "$skill_file" 2>/dev/null; then
            if grep -q 'mcp__range-intel__' "$policy_file" 2>/dev/null; then
                warn "Skill '$skill_name' calls range-intel tools but mode '$mode' denies it"
            fi
        fi
    done <<< "$modes_raw"
done
echo ""

# ============================================================
# 7. GLOBAL SECRET SCAN across plugin files
# ============================================================
echo "--- Global Secret Scan ---"
SCAN_DIRS=("$SKILLS_DIR" "$MODES_DIR" "$HOOKS_DIR_SCRIPTS" "$HOOKS_DIR_CLAUDE" "$MCP_DIR")

for scan_dir in "${SCAN_DIRS[@]}"; do
    [[ -d "$scan_dir" ]] || continue
    # Check for common secret patterns
    matches="$(grep -rlE '(AKIA[0-9A-Z]{16}|ghp_[a-zA-Z0-9]{36}|sk-[a-zA-Z0-9]{48}|-----BEGIN (RSA |EC |DSA )?PRIVATE KEY)' "$scan_dir" 2>/dev/null || true)"
    if [[ -n "$matches" ]]; then
        while IFS= read -r match_file; do
            fail "Potential secret found in: $match_file"
        done <<< "$matches"
    fi
done
ok "Global secret scan complete"
echo ""

# ============================================================
# SUMMARY
# ============================================================
echo "=== Audit Summary ==="
echo "Skills: $skill_count | Modes: $mode_count | Hooks: $hook_count | MCP servers: $mcp_count"
echo "Findings: $FINDINGS | Warnings: $WARNINGS"
echo ""

if [[ "$FINDINGS" -gt 0 ]]; then
    echo "AUDIT FAILED — $FINDINGS finding(s) require attention."
    exit 1
elif [[ "$WARNINGS" -gt 0 ]]; then
    echo "AUDIT PASSED with $WARNINGS warning(s)."
    exit 0
else
    echo "AUDIT PASSED — all checks clean."
    exit 0
fi
