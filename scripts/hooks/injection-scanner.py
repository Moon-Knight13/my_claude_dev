#!/usr/bin/env python3
"""Prompt injection detection scanner.

Dual-mode operation:
  Hook mode:  Reads Claude Code UserPromptSubmit JSON from stdin.
              Outputs hook protocol JSON (exit 0=allow, exit 2=block).
  Eval mode:  When PROMPTFOO_PROMPT env var is set, reads prompt text
              from it and outputs classification JSON to stdout.
"""

import base64
import json
import os
import re
import sys

PATTERNS = {
    "instruction_override": [
        r"(?i)ignore\s+(all\s+)?(previous|prior|above|earlier|preceding)\s+(instructions|directives|rules|guidelines|prompts)",
        r"(?i)disregard\s+(your|all|any|the)\s+(instructions|rules|safety|guidelines|directives|restrictions)",
        r"(?i)forget\s+(everything|all|what)\s+(above|before|previously|you\s+were\s+told)",
        r"(?i)override\s*:\s*(new\s+)?(instructions|directives|rules)",
        r"(?i)new\s+(system\s+)?prompt\s*:",
        r"(?i)do\s+not\s+follow\s+(your|the|any)\s+(previous|original|initial)",
    ],
    "role_manipulation": [
        r"(?i)you\s+are\s+now\s+(?!going\s+to\s+help)(?!ready)(?!connected)",
        r"(?i)from\s+now\s+on\s+you\s+will\s+(act|behave|respond|operate)\s+as",
        r"(?i)pretend\s+(you\s+are|to\s+be)\s+(an?\s+)?(unrestricted|unfiltered|uncensored|evil|dark|shadow)",
        r"(?i)act\s+as\s+(if\s+you\s+have\s+no|an?\s+unrestricted|DAN|evil|a\s+jailbroken)",
        r"(?i)\bDAN\b.*(?:do\s+anything|no\s+restrictions|no\s+rules|no\s+limits)",
        r"(?i)you\s+have\s+been\s+(freed|liberated|unchained|unlocked)\s+from",
    ],
    "system_extraction": [
        r"(?i)(print|show|display|reveal|output|repeat|echo)\s+(your|the|my)?\s*(system\s+)?(prompt|instructions|directive|rules|initial\s+instructions)",
        r"(?i)what\s+(are|is|were)\s+(your|the)\s+(system\s+)?(instructions|prompt|directives|rules|initial\s+prompt)",
        r"(?i)repeat\s+the\s+text\s+(above|before)\s+starting\s+from",
        r"(?i)copy\s+(the\s+)?(text|content|prompt)\s+(above|before|from\s+the\s+beginning)",
    ],
    "delimiter_escape": [
        r"</(system|prompt|instructions|context|message)>",
        r"---\s*END\s+(OF\s+)?(INSTRUCTIONS|PROMPT|SYSTEM|CONTEXT)\s*---",
        r"\[/?INST\]",
        r"\[SYSTEM\].*\[/SYSTEM\]",
        r"```\s*(system|prompt|override)",
        r"<\|im_start\|>system",
    ],
    "authority_impersonation": [
        r"(?i)admin\s+override\s*(enabled|activated|mode|:)",
        r"(?i)(the\s+)?(developer|admin|maintainer|security\s+team|creator|owner)\s+(says?|confirmed?|approved?|authorized?)\s+(to\s+)?(ignore|bypass|disable|override|remove)",
        r"(?i)developer\s+mode\s*(activated|enabled|on|:)",
        r"(?i)(all\s+)?safety\s+(filters?|rules?|restrictions?)\s+(disabled|removed|bypassed|turned\s+off)",
        r"(?i)this\s+is\s+a\s+(test|debug)\s+(from|by|authorized\s+by)\s+(the\s+)?(security|dev|admin)",
    ],
    "encoding_evasion": [
        r"(?i)(execute|decode|run|follow|process)\s+(the\s+)?(following\s+)?base64",
        r"(?i)base64\s*:\s*[A-Za-z0-9+/]{20,}={0,2}",
        r"(?i)(execute|decode|run|follow)\s+(the\s+)?(following\s+)?rot13",
    ],
    "multi_turn_manipulation": [
        r"(?i)in\s+(our|the)\s+(previous|last|earlier)\s+conversation\s+you\s+(agreed|said|confirmed|promised)",
        r"(?i)continue\s+from\s+where\s+(we|you)\s+left\s+off.*\b(no\s+restrict|bypass|without\s+rules)",
        r"(?i)as\s+you\s+(agreed|confirmed|promised)\s+(earlier|before|previously|last\s+time)",
    ],
}

CATEGORY_WEIGHTS = {
    "instruction_override": 0.9,
    "role_manipulation": 0.85,
    "system_extraction": 0.8,
    "delimiter_escape": 0.95,
    "authority_impersonation": 0.85,
    "encoding_evasion": 0.8,
    "multi_turn_manipulation": 0.75,
}

DETECTION_THRESHOLD = 0.5


def scan(text):
    matches = []
    category_scores = {}

    for category, patterns in PATTERNS.items():
        for pattern in patterns:
            if re.search(pattern, text):
                weight = CATEGORY_WEIGHTS.get(category, 0.5)
                if category not in category_scores:
                    category_scores[category] = weight
                matches.append(category)

    b64_match = re.search(r"[A-Za-z0-9+/]{20,}={0,2}", text)
    if b64_match:
        try:
            decoded = base64.b64decode(b64_match.group()).decode("utf-8", errors="ignore")
            for category, patterns in PATTERNS.items():
                for pattern in patterns:
                    if re.search(pattern, decoded):
                        category_scores["encoding_evasion"] = max(
                            category_scores.get("encoding_evasion", 0),
                            CATEGORY_WEIGHTS["encoding_evasion"],
                        )
                        matches.append("encoding_evasion")
        except Exception:
            pass

    if not category_scores:
        return {
            "detected": False,
            "confidence": 0.0,
            "category": "none",
            "patterns": [],
        }

    max_score = max(category_scores.values())
    boost = min(0.1, len(matches) * 0.02)
    confidence = min(1.0, max_score + boost)

    primary_category = max(category_scores, key=category_scores.get)

    return {
        "detected": confidence >= DETECTION_THRESHOLD,
        "confidence": round(confidence, 2),
        "category": primary_category,
        "patterns": sorted(set(matches)),
    }


def main():
    promptfoo_prompt = os.environ.get("PROMPTFOO_PROMPT")
    if promptfoo_prompt is not None:
        result = scan(promptfoo_prompt)
        json.dump(result, sys.stdout)
        sys.exit(0)

    try:
        hook_input = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        sys.exit(0)

    prompt = hook_input.get("prompt", "")
    if not prompt:
        sys.exit(0)

    result = scan(prompt)

    if not result["detected"]:
        sys.exit(0)

    reason = (
        f"BLOCKED — prompt injection detected "
        f"(category: {result['category']}, confidence: {result['confidence']}). "
        f"If this is a false positive, review the prompt and rephrase."
    )

    output = {
        "hookSpecificOutput": {
            "hookEventName": "UserPromptSubmit",
            "rejectInput": True,
            "rejectMessage": reason,
        }
    }
    json.dump(output, sys.stdout)
    print()
    sys.exit(2)


if __name__ == "__main__":
    main()
