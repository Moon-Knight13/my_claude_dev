#!/usr/bin/env bash
# pretooluse-gitlab-write-guard.sh — PreToolUse Bash guard.
#
# Limits writes to the shared GitLab to our namespace.
# PAT has full API scope across ~50 developers; this hook restricts what
# Claude can touch to prevent accidental writes outside our projects.
#
# Configure via env vars:
#   GITLAB_GUARD_HOST           — GitLab hostname to guard
#   GITLAB_GUARD_BRANCH_PREFIX  — allowed branch namespace (e.g. dev-001)
#   GITLAB_GUARD_MR_PROJECT     — project path allowed for MR creation (e.g. core/deploy-automation)
#
# Rules:
#   1. Branch pushes: only $GITLAB_GUARD_BRANCH_PREFIX/* or feat/$GITLAB_GUARD_BRANCH_PREFIX-* prefixes
#   2. MR creation:   only in $GITLAB_GUARD_MR_PROJECT project
#   3. MR comments:   allowed (low risk)
#   4. Issue/board writes: POST (create) only, no PUT/DELETE on others' items
#   5. Wiki writes:   vulns-docs namespace only
#   6. GET requests:  always pass
#
# Exit 0 with no output = allow.
# Exit 0 with deny JSON = block.
set -euo pipefail

GITLAB_HOST="${GITLAB_GUARD_HOST:-git.example.range.local}"
BRANCH_PREFIX="${GITLAB_GUARD_BRANCH_PREFIX:-dev-001}"
MR_PROJECT="${GITLAB_GUARD_MR_PROJECT:-core/deploy-automation}"
MR_PROJECT_ENCODED="${MR_PROJECT//\//%2F}"

input="$(cat)"
cmd="$(printf '%s' "$input" | python3 -I -c 'import sys,json
try: print(json.load(sys.stdin).get("tool_input",{}).get("command",""))
except Exception: print("")' 2>/dev/null || true)"

[[ -z "$cmd" ]] && exit 0

# Strip heredoc bodies and multi-line string content to avoid matching
# on example text in gh pr create, commit messages, etc.
cmd_check="$(printf '%s' "$cmd" | sed "/<<[[:space:]]*['\"]\\{0,1\\}EOF/,/^EOF/d")"

# Helper: emit deny decision (JSON-safe via python)
deny() {
    python3 -I -c '
import json, sys
reason = "GitLab write guard: " + sys.argv[1]
out = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": reason}}
print(json.dumps(out))
' "$1"
    exit 0
}

# --- git push to GitLab ---
if printf '%s' "$cmd_check" | grep -qiE 'git\s+((-[Cc]\s+\S+\s+)*)push\b' &&
   printf '%s' "$cmd_check" | grep -qiF "$GITLAB_HOST"; then

    push_args="$(printf '%s' "$cmd_check" | sed -E 's/.*git\s+((-[Cc]\s+\S+\s+)*)push\s*//')"

    if printf '%s' "$push_args" | grep -qE "(^|\s|:)(${BRANCH_PREFIX}/|feat/${BRANCH_PREFIX}-)"; then
        exit 0
    fi

    if printf '%s' "$push_args" | grep -qE "origin\s+(${BRANCH_PREFIX}/|feat/${BRANCH_PREFIX}-)"; then
        exit 0
    fi

    deny "Push blocked — only ${BRANCH_PREFIX}/* or feat/${BRANCH_PREFIX}-* branches allowed on $GITLAB_HOST."
fi

# --- curl to GitLab API ---
if printf '%s' "$cmd_check" | grep -qiF "$GITLAB_HOST" &&
   printf '%s' "$cmd_check" | grep -qi 'curl\b'; then

    # GET requests always pass
    if printf '%s' "$cmd_check" | grep -qiE '\bcurl\b' &&
       ! printf '%s' "$cmd_check" | grep -qiE -- '-X\s*(POST|PUT|PATCH|DELETE)|--request\s*(POST|PUT|PATCH|DELETE)|-d\s|--data\b|--data-raw\b|--data-binary\b|--data-urlencode\b|-F\s|--form\b'; then
        exit 0
    fi

    # MR notes/comments: always allowed (low risk)
    if printf '%s' "$cmd_check" | grep -qiE '/merge_requests/[0-9]+/notes'; then
        exit 0
    fi

    # MR creation: only in configured project
    if printf '%s' "$cmd_check" | grep -qiE '/merge_requests(\s|$|[?"])'; then
        if printf '%s' "$cmd_check" | grep -qiF "$MR_PROJECT" ||
           printf '%s' "$cmd_check" | grep -qiF "$MR_PROJECT_ENCODED"; then
            exit 0
        fi
        deny "MR creation blocked — only allowed in $MR_PROJECT project."
    fi

    # Issue/board writes: POST (create) allowed, PUT/DELETE blocked
    if printf '%s' "$cmd_check" | grep -qiE '/(issues|boards|board_lists)'; then
        if printf '%s' "$cmd_check" | grep -qiE -- '-X\s*(PUT|PATCH|DELETE)|--request\s*(PUT|PATCH|DELETE)'; then
            deny "Issue/board modification blocked — only POST (create) allowed."
        fi
        exit 0
    fi

    # Wiki writes: only vulns-docs namespace
    if printf '%s' "$cmd_check" | grep -qiE '/wikis'; then
        if printf '%s' "$cmd_check" | grep -qiE '(vulns-docs|vulns_docs)'; then
            exit 0
        fi
        deny "Wiki write blocked — only vulns-docs namespace allowed."
    fi

    # Catch-all: block unrecognized write endpoints
    if printf '%s' "$cmd_check" | grep -qiE -- '-X\s*(POST|PUT|PATCH|DELETE)|--request\s*(POST|PUT|PATCH|DELETE)|-d\s|--data\b|--data-raw\b|--data-binary\b|--data-urlencode\b|-F\s|--form\b'; then
        deny "Unrecognized GitLab API write blocked. Allowed: MR in $MR_PROJECT, MR comments, issue creation, vulns-docs wiki."
    fi
fi

exit 0
