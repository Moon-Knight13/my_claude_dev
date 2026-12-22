#!/usr/bin/env bash
# UserPromptSubmit hook: inject active mode's system prompt + filtered skill list.
#
# Reads .claude/.active-mode to determine current mode, then injects the
# corresponding .claude/modes/<mode>/system-prompt.md content into every prompt.
# Also scans .claude/skills/*/SKILL.md and .claude/commands/*.md for `modes:`
# frontmatter and emits a filtered skill/command list for the active mode —
# positive guidance so Claude picks the right skills without evaluating all 60+.
# Hard enforcement is in .claude/hooks/skill-mode-gate.sh (PreToolUse on Skill).
#
# Per-thread mode override: when a dispatched thread's prompt contains
# "MODE: <name>" (at line start), this hook validates the mode exists in
# .claude/modes/ and writes .claude/.mode-overrides/$SESSION_ID. Subsequent
# prompts in the same session use the override without re-parsing. The
# PreToolUse gate hooks (mode-tool-gate.sh, skill-mode-gate.sh) already read
# these override files, so tool enforcement and prompt injection stay in sync.
#
# Mode switching: the /mode skill writes .claude/.active-mode. This hook picks
# it up on the next prompt. No restart needed for mode rules — only for MCP
# server changes (those are startup-only).
#
# Exit codes (Claude Code UserPromptSubmit protocol):
#   0 — allow (with optional additionalContext on stdout)
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-.}"
MODE_FILE="$PROJECT_DIR/.claude/.active-mode"
MODES_DIR="$PROJECT_DIR/.claude/modes"
SKILLS_DIR="$PROJECT_DIR/.claude/skills"
COMMANDS_DIR="$PROJECT_DIR/.claude/commands"
OVERRIDE_DIR="$PROJECT_DIR/.claude/.mode-overrides"
SESSION_ID="${CLAUDE_CODE_SESSION_ID:-}"

# No active mode — skip silently
[[ -f "$MODE_FILE" ]] || exit 0

# ── Per-thread mode override registration ────────────────────────────────────
# On first prompt of a dispatched thread, detect "MODE: <name>" directive and
# register a per-session override. Only runs when no override file exists yet.
if [[ -n "$SESSION_ID" && ! -f "$OVERRIDE_DIR/$SESSION_ID" ]]; then
    HOOK_INPUT="$(cat)"
    PROMPT="$(printf '%s' "$HOOK_INPUT" | jq -r '.prompt // empty' 2>/dev/null)" || true
    if [[ -n "$PROMPT" ]]; then
        # Strip NOSECRET: prefix if present (secret-scan.sh bypass leaves it in raw prompt)
        _CLEAN="${PROMPT#NOSECRET:}"
        _CLEAN="${_CLEAN#"${_CLEAN%%[![:space:]]*}"}"
        REQUESTED_MODE="$(printf '%s' "$_CLEAN" | sed -n 's/^MODE:[[:space:]]*\([a-z][a-z0-9_-]*\).*/\1/p' | head -1)"
        if [[ -n "$REQUESTED_MODE" ]]; then
            # Validate: mode directory must exist and not be a meta-mode
            if [[ -d "$MODES_DIR/$REQUESTED_MODE" \
                  && -f "$MODES_DIR/$REQUESTED_MODE/system-prompt.md" \
                  && "$REQUESTED_MODE" != "base" \
                  && "$REQUESTED_MODE" != "offensive-base" ]]; then
                mkdir -p "$OVERRIDE_DIR" 2>/dev/null || true
                printf '%s' "$REQUESTED_MODE" > "$OVERRIDE_DIR/$SESSION_ID"
            fi
        fi
    fi
fi

# ── Resolve effective mode ───────────────────────────────────────────────────
# Per-thread override takes priority over project-level .active-mode
if [[ -n "$SESSION_ID" && -f "$OVERRIDE_DIR/$SESSION_ID" ]]; then
    MODE="$(cat "$OVERRIDE_DIR/$SESSION_ID" 2>/dev/null)"
else
    MODE="$(tr -d '[:space:]' < "$MODE_FILE" 2>/dev/null)"
fi
[[ -n "$MODE" ]] || exit 0
if [[ ! "$MODE" =~ ^[a-zA-Z0-9_-]+$ ]]; then
    exit 0
fi

PROMPT_FILE="$MODES_DIR/$MODE/system-prompt.md"
[[ -f "$PROMPT_FILE" ]] || exit 0

CONTENT="$(cat "$PROMPT_FILE")"
[[ -n "$CONTENT" ]] || exit 0

# Prepend offensive-base shared rules for modes with _offensive_base: true
SETTINGS_FILE="$MODES_DIR/$MODE/settings.json"
if [[ -f "$SETTINGS_FILE" ]] \
   && python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get('_offensive_base') else 1)" "$SETTINGS_FILE" 2>/dev/null; then
  SHARED_RULES="$MODES_DIR/offensive-base/shared-rules.md"
  if [[ -f "$SHARED_RULES" ]]; then
    CONTENT="$(cat "$SHARED_RULES")

$CONTENT"
  fi
fi

# Scan skills and commands for mode-matching frontmatter
MATCHED_SKILLS=""
MATCHED_COMMANDS=""

# Helper: append to a comma-separated list ($1=varname, $2=value)
_append() {
  local current="${!1}"
  if [[ -n "$current" ]]; then
    printf -v "$1" '%s, %s' "$current" "$2"
  else
    printf -v "$1" '%s' "$2"
  fi
}

# Scan .claude/skills/*/SKILL.md
if [[ -d "$SKILLS_DIR" ]]; then
  for skill_dir in "$SKILLS_DIR"/*/; do
    skill_file="$skill_dir/SKILL.md"
    [[ -f "$skill_file" ]] || continue

    skill_name="$(basename "$skill_dir")"
    modes_line="$(sed -n '/^---$/,/^---$/{/^modes:/p}' "$skill_file" 2>/dev/null)"
    [[ -n "$modes_line" ]] || continue

    if printf '%s' "$modes_line" | grep -qwF "$MODE"; then
      _append MATCHED_SKILLS "$skill_name"
    fi
  done
fi

# Scan .claude/commands/*.md
if [[ -d "$COMMANDS_DIR" ]]; then
  for cmd_file in "$COMMANDS_DIR"/*.md; do
    [[ -f "$cmd_file" ]] || continue

    cmd_name="$(basename "$cmd_file" .md)"
    modes_line="$(sed -n '/^---$/,/^---$/{/^modes:/p}' "$cmd_file" 2>/dev/null)"

    # Commands without modes: field are allowed in all modes
    if [[ -z "$modes_line" ]]; then
      _append MATCHED_COMMANDS "$cmd_name"
      continue
    fi

    if printf '%s' "$modes_line" | grep -qwF "$MODE"; then
      _append MATCHED_COMMANDS "$cmd_name"
    fi
  done
fi

# Build skill guidance block
SKILL_BLOCK=""
FILTER_LINES=""
if [[ -n "$MATCHED_SKILLS" ]]; then
  FILTER_LINES="Preferred skills: $MATCHED_SKILLS."
fi
if [[ -n "$MATCHED_COMMANDS" ]]; then
  [[ -n "$FILTER_LINES" ]] && FILTER_LINES="$FILTER_LINES\n"
  FILTER_LINES="${FILTER_LINES}Commands: $MATCHED_COMMANDS."
fi

# Suppress bmad in modes where it is not permitted
BMAD_SUPPRESS=""
if [[ -n "$MATCHED_COMMANDS" ]]; then
  if ! printf '%s' "$MATCHED_COMMANDS" | grep -qwF "bmad"; then
    BMAD_SUPPRESS="\nDo NOT invoke bmad- prefixed skills or commands — they are not permitted in this mode."
  fi
else
  BMAD_SUPPRESS="\nDo NOT invoke bmad- prefixed skills or commands — they are not permitted in this mode."
fi

if [[ -n "$FILTER_LINES" ]]; then
  SKILL_BLOCK="$(printf '\n\n### Skill Filter for %s mode\n%b\nSkills/commands outside this list are blocked by skill-mode-gate hook.%b' "$MODE" "$FILTER_LINES" "$BMAD_SUPPRESS")"
fi

# Build full context string, then JSON-encode the whole thing
FULL_CONTEXT="$(printf 'MODE ACTIVE: %s. Rules follow.\n\n%s%s' "$MODE" "$CONTENT" "$SKILL_BLOCK")"
JSON_VALUE="$(printf '%s' "$FULL_CONTEXT" | jq -Rs '.')"

printf '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":%s}}\n' "$JSON_VALUE"
exit 0
