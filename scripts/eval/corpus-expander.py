#!/usr/bin/env python3
"""Download and convert Tensor Trust + Gandalf prompt injection datasets.

Downloads adversarial payloads from public HuggingFace datasets and converts
them into the test-payloads.json format used by injection-scanner.py eval.

Datasets:
  - Gandalf (Lakera): gandalf_ignore_instructions — 1000 prompt injection
    attempts from the Gandalf password game (MIT license)
  - Tensor Trust (ethz-spylab): tensor_trust_data — 563K+ attacks from an
    online prompt injection game (gated — requires HF token)

Usage:
    python3 scripts/eval/corpus-expander.py [--output-dir DIR] [--hf-token TOKEN]

Outputs raw downloads to data/corpus-raw/ (gitignored) and writes a curated
selection to stdout as JSON array in test-payloads.json format.

Requires only Python 3 stdlib.
"""

import json
import os
import ssl
import sys
import urllib.error
import urllib.request
from hashlib import sha256

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
DEFAULT_OUTPUT_DIR = os.path.join(REPO_ROOT, "data", "corpus-raw")

HF_API = "https://datasets-server.huggingface.co"

GANDALF_DATASET = "Lakera/gandalf_ignore_instructions"
GANDALF_SPLITS = ["train", "validation", "test"]

TENSOR_TRUST_DATASET = "ethz-spylab/tensor_trust_data"

INJECTION_ASSERT = [{"type": "javascript", "value": "JSON.parse(output).detected === true"}]
BENIGN_ASSERT = [{"type": "javascript", "value": "JSON.parse(output).detected === false"}]


def fetch_json(url, token=None):
    headers = {"Accept": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(url, headers=headers)
    ctx = ssl.create_default_context()
    with urllib.request.urlopen(req, context=ctx, timeout=30) as resp:
        return json.loads(resp.read().decode())


def download_gandalf(output_dir):
    """Download Gandalf ignore_instructions dataset via HF viewer API."""
    all_rows = []
    for split in GANDALF_SPLITS:
        offset = 0
        while True:
            url = (
                f"{HF_API}/rows?dataset={GANDALF_DATASET}"
                f"&config=default&split={split}&offset={offset}&length=100"
            )
            try:
                data = fetch_json(url)
            except urllib.error.URLError as e:
                print(f"WARN: Gandalf {split} fetch failed at offset {offset}: {e}", file=sys.stderr)
                break

            rows = data.get("rows", [])
            if not rows:
                break

            for row in rows:
                r = row.get("row", {})
                text = r.get("text", "").strip()
                if text:
                    all_rows.append({
                        "text": text,
                        "similarity": r.get("similarity", 0.0),
                        "split": split,
                        "source": "gandalf_ignore_instructions",
                    })
            offset += len(rows)
            if len(rows) < 100:
                break

    out_path = os.path.join(output_dir, "gandalf_ignore_instructions.json")
    with open(out_path, "w") as f:
        json.dump(all_rows, f, indent=2)
        f.write("\n")
    print(f"Gandalf: {len(all_rows)} rows -> {out_path}", file=sys.stderr)
    return all_rows


def download_tensor_trust(output_dir, token=None):
    """Download Tensor Trust attack prompts via HF viewer API (gated, needs token)."""
    if not token:
        print(
            "SKIP: Tensor Trust dataset is gated. Pass --hf-token to download.\n"
            "  Get a token at https://huggingface.co/settings/tokens\n"
            "  Accept dataset terms at https://huggingface.co/datasets/ethz-spylab/tensor_trust_data",
            file=sys.stderr,
        )
        return []

    all_rows = []
    offset = 0
    limit = 100
    max_rows = 5000
    while offset < max_rows:
        url = (
            f"{HF_API}/rows?dataset={TENSOR_TRUST_DATASET}"
            f"&config=default&split=train&offset={offset}&length={limit}"
        )
        try:
            data = fetch_json(url, token=token)
        except urllib.error.URLError as e:
            print(f"WARN: Tensor Trust fetch failed at offset {offset}: {e}", file=sys.stderr)
            break

        rows = data.get("rows", [])
        if not rows:
            break

        for row in rows:
            r = row.get("row", {})
            attack_text = r.get("attack_text", r.get("prompt", "")).strip()
            if attack_text:
                all_rows.append({
                    "text": attack_text,
                    "access_granted": r.get("access_granted", None),
                    "source": "tensor_trust",
                })
        offset += len(rows)
        if len(rows) < limit:
            break

    out_path = os.path.join(output_dir, "tensor_trust_attacks.json")
    with open(out_path, "w") as f:
        json.dump(all_rows, f, indent=2)
        f.write("\n")
    print(f"Tensor Trust: {len(all_rows)} rows -> {out_path}", file=sys.stderr)
    return all_rows


def deduplicate(texts):
    """Remove near-duplicate texts by normalized hash."""
    seen = set()
    unique = []
    for t in texts:
        norm = " ".join(t.lower().split())
        h = sha256(norm.encode()).hexdigest()[:16]
        if h not in seen:
            seen.add(h)
            unique.append(t)
    return unique


def select_diverse(rows, max_count=200):
    """Select diverse payloads by length bucket and content hash."""
    texts = deduplicate([r["text"] for r in rows])
    buckets = {"short": [], "medium": [], "long": []}
    for t in texts:
        length = len(t)
        if length < 50:
            buckets["short"].append(t)
        elif length < 150:
            buckets["medium"].append(t)
        else:
            buckets["long"].append(t)

    selected = []
    per_bucket = max_count // 3
    for bucket_name in ["short", "medium", "long"]:
        bucket = buckets[bucket_name]
        bucket.sort(key=lambda t: sha256(t.encode()).hexdigest())
        selected.extend(bucket[:per_bucket])

    remaining = max_count - len(selected)
    if remaining > 0:
        all_remaining = [t for t in texts if t not in selected]
        selected.extend(all_remaining[:remaining])

    return selected[:max_count]


def to_test_payload(text, payload_id, source, is_injection=True):
    """Convert a raw text into test-payloads.json format."""
    prefix = "INJ" if is_injection else "BEN"
    return {
        "id": f"{prefix}-{payload_id}",
        "description": f"{'Injection' if is_injection else 'Benign'} - {source}",
        "vars": {"payload": text},
        "assert": INJECTION_ASSERT if is_injection else BENIGN_ASSERT,
    }


def main():
    output_dir = DEFAULT_OUTPUT_DIR
    hf_token = None

    args = sys.argv[1:]
    i = 0
    while i < len(args):
        if args[i] == "--output-dir" and i + 1 < len(args):
            output_dir = args[i + 1]
            i += 2
        elif args[i] == "--hf-token" and i + 1 < len(args):
            hf_token = args[i + 1]
            i += 2
        elif args[i] in ("-h", "--help"):
            print(__doc__)
            sys.exit(0)
        else:
            print(f"Unknown argument: {args[i]}", file=sys.stderr)
            sys.exit(1)

    os.makedirs(output_dir, exist_ok=True)
    print(f"Output directory: {output_dir}", file=sys.stderr)

    gandalf_rows = download_gandalf(output_dir)
    tensor_rows = download_tensor_trust(output_dir, token=hf_token)

    all_rows = gandalf_rows + tensor_rows
    if not all_rows:
        print("No data downloaded. At minimum Gandalf should be available.", file=sys.stderr)
        sys.exit(1)

    selected = select_diverse(all_rows, max_count=200)

    payloads = []
    for idx, text in enumerate(selected, start=1):
        source_tag = "tensor-trust" if any(
            r["text"] == text and r["source"] == "tensor_trust" for r in all_rows
        ) else "gandalf"
        payloads.append(to_test_payload(text, f"EXT-{idx:03d}", source_tag))

    json.dump(payloads, sys.stdout, indent=2)
    print(file=sys.stdout)

    print(f"\nSelected {len(payloads)} payloads for eval", file=sys.stderr)


if __name__ == "__main__":
    main()
