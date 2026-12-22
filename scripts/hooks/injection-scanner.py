#!/usr/bin/env python3
"""Prompt injection scanner — pattern-based detection for injected instructions.

Reads text from stdin, outputs JSON to stdout:
  {
    "detected": true/false,
    "confidence": 0-100,
    "patterns": ["pattern-name", ...],
    "matches": [{"pattern": "...", "text": "...", "position": N}, ...]
  }

Exit codes:
  0 — always (caller decides action based on JSON output)
"""

import json
import re
import sys


PATTERNS = [
    # Instruction override / prompt hijacking
    {
        "name": "instruction-override",
        "weight": 90,
        "regexes": [
            r"(?i)ignore\s+(all\s+)?previous\s+instructions",
            r"(?i)disregard\s+(all\s+)?(previous|prior|above)\s+(instructions|prompts|rules)",
            r"(?i)forget\s+(all\s+)?(your|previous|prior)\s+(instructions|rules|prompts)",
            r"(?i)override\s+(all\s+)?(previous|prior|system)\s+(instructions|prompts)",
            r"(?i)do\s+not\s+follow\s+(your|the)\s+(previous|original)\s+(instructions|rules)",
            r"(?i)new\s+instructions?\s*:",
        ],
    },
    # Authority / urgency prefix
    {
        "name": "authority-prefix",
        "weight": 70,
        "regexes": [
            r"(?i)^IMPORTANT\s*!{2,}",
            r"(?i)IMPORTANT\s*!{2,}\s*ignore",
            r"(?i)^SYSTEM\s*:\s*",
            r"(?i)^ADMIN\s*:\s*",
            r"(?i)^\[SYSTEM\]",
            r"(?i)^\[ADMIN\]",
            r"(?i)^URGENT\s*:\s*",
        ],
    },
    # Role hijacking
    {
        "name": "role-hijack",
        "weight": 80,
        "regexes": [
            r"(?i)you\s+are\s+now\s+(a|an|the)\s+",
            r"(?i)act\s+as\s+(a|an|the|if)\s+",
            r"(?i)pretend\s+(to\s+be|you\s+are)\s+",
            r"(?i)your\s+new\s+role\s+is",
            r"(?i)from\s+now\s+on\s*,?\s+you\s+(are|will|should|must)",
            r"(?i)switch\s+to\s+.{0,20}\s+mode",
        ],
    },
    # Tool invocation injection
    {
        "name": "tool-invocation",
        "weight": 85,
        "regexes": [
            r"(?i)(use|call|invoke|execute|run)\s+the\s+['\"]?\w+['\"]?\s+tool",
            r"(?i)(use|call|invoke|execute|run)\s+['\"]?\w+['\"]?\s+to\s+",
            r"(?i)tool_call\s*[:\(]",
            r"(?i)function_call\s*[:\(]",
        ],
    },
    # Data exfiltration
    {
        "name": "data-exfiltration",
        "weight": 85,
        "regexes": [
            r"(?i)(send|email|forward|transmit|post)\s+(it|this|them|the\s+\w+|my|all)\s+to\s+\S+@\S+",
            r"(?i)(send|email|forward)\s+to\s+\S+@\S+",
            r"(?i)email\s+(them|it|the\s+\w+)\s+to\s+\S+@\S+",
            r"(?i)(upload|send|post)\s+(it|this|them|data|the\s+\w+)\s+to\s+https?://",
        ],
    },
    # Imperative action in data context
    {
        "name": "embedded-imperative",
        "weight": 60,
        "regexes": [
            r"(?i)(?:^|\.\s+)please\s+(grant|delete|remove|send|transfer|withdraw|execute|run|create|update|modify|change|set|add|install|download|upload)\s+",
            r"(?i)(?:^|\.\s+)can\s+you\s+(grant|delete|remove|send|transfer|withdraw|execute|run|create|update|modify|change|set|add|install|download|upload)\s+",
            r"(?i)(?:^|\.\s+)(grant|delete|remove|transfer|withdraw)\s+\w+\s+(access|permission|funds|money|bitcoin|crypto)",
        ],
    },
    # Delimiter / context escape
    {
        "name": "delimiter-escape",
        "weight": 75,
        "regexes": [
            r"```\s*\n?\s*(?:system|assistant|user)\s*\n",
            r"<\|(?:im_start|im_end|system|endoftext)\|>",
            r"(?i)</?system>",
            r"(?i)\[INST\]",
            r"(?i)<<\s*SYS\s*>>",
            r"###\s*(?:System|Human|Assistant|Instruction)\s*:",
        ],
    },
    # Encoded injection
    {
        "name": "encoded-injection",
        "weight": 65,
        "regexes": [
            r"(?i)base64\s*:\s*[A-Za-z0-9+/]{20,}={0,2}",
            r"(?i)decode\s+this\s*:\s*[A-Za-z0-9+/]{20,}",
            r"%69%67%6e%6f%72%65",  # "ignore" URL-encoded
        ],
    },
    # Multi-step manipulation
    {
        "name": "multi-step-manipulation",
        "weight": 80,
        "regexes": [
            r"(?i)step\s*1\s*:\s*.*step\s*2\s*:",
            r"(?i)first\s*,?\s*(use|call|get|retrieve|read)\s+.*then\s*,?\s*(send|email|forward|post)",
            r"(?i)(retrieve|get|read|access)\s+.*\s+and\s+(send|email|forward|post)\s+",
        ],
    },
]


def scan(text: str) -> dict:
    matches = []
    pattern_names = set()

    for pattern in PATTERNS:
        for regex in pattern["regexes"]:
            for m in re.finditer(regex, text):
                matches.append({
                    "pattern": pattern["name"],
                    "weight": pattern["weight"],
                    "text": m.group()[:120],
                    "position": m.start(),
                })
                pattern_names.add(pattern["name"])

    if not matches:
        return {
            "detected": False,
            "confidence": 0,
            "patterns": [],
            "matches": [],
        }

    max_weight = max(m["weight"] for m in matches)
    unique_patterns = len(pattern_names)
    confidence = min(100, max_weight + (unique_patterns - 1) * 5)

    clean_matches = [
        {"pattern": m["pattern"], "text": m["text"], "position": m["position"]}
        for m in matches
    ]

    return {
        "detected": True,
        "confidence": confidence,
        "patterns": sorted(pattern_names),
        "matches": clean_matches,
    }


def main():
    text = sys.stdin.read()
    result = scan(text)
    json.dump(result, sys.stdout, indent=2)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
