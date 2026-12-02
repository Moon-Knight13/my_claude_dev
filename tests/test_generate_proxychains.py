#!/usr/bin/env python3
"""Tests for scripts/generate-proxychains.py."""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import yaml

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "generate-proxychains.py"
SCHEMA_DIR = Path(__file__).resolve().parent.parent / "schemas"


def run_script(*args):
    return subprocess.run(
        [sys.executable, str(SCRIPT), *args],
        capture_output=True,
        text=True,
    )


def write_yaml(tmp_dir, doc, name="engagement.yaml"):
    p = Path(tmp_dir) / name
    p.write_text(yaml.dump(doc))
    return str(p)


SAMPLE_DOC = {
    "metadata": {"id": "test-engagement", "operator": "tester"},
    "socks_proxies": [
        {
            "id": "socks-fw",
            "foothold_agent": "agent-fw",
            "listen_host": "127.0.0.1",
            "listen_port": 1080,
            "type": "socks5",
            "status": "active",
            "reachable_nets": ["10.0.0.0/24"],
        },
        {
            "id": "socks-dc",
            "foothold_agent": "agent-dc",
            "listen_host": "127.0.0.1",
            "listen_port": 1081,
            "type": "socks4",
            "status": "active",
            "reachable_nets": ["10.1.0.0/24"],
        },
        {
            "id": "socks-down",
            "foothold_agent": "agent-old",
            "listen_host": "127.0.0.1",
            "listen_port": 1082,
            "type": "socks5",
            "status": "down",
        },
    ],
}


class TestGenerate(unittest.TestCase):
    def test_stdout_output(self):
        with tempfile.TemporaryDirectory() as td:
            p = write_yaml(td, SAMPLE_DOC)
            r = run_script("generate", p)
            self.assertEqual(r.returncode, 0)
            self.assertIn("socks5 127.0.0.1 1080", r.stdout)
            self.assertIn("socks4 127.0.0.1 1081", r.stdout)
            self.assertNotIn("1082", r.stdout)

    def test_proxylist_header(self):
        with tempfile.TemporaryDirectory() as td:
            p = write_yaml(td, SAMPLE_DOC)
            r = run_script("generate", p)
            self.assertIn("[ProxyList]", r.stdout)

    def test_managed_markers(self):
        with tempfile.TemporaryDirectory() as td:
            p = write_yaml(td, SAMPLE_DOC)
            r = run_script("generate", p)
            self.assertIn("BEGIN engagement-managed", r.stdout)
            self.assertIn("END engagement-managed", r.stdout)

    def test_reachable_nets_comment(self):
        with tempfile.TemporaryDirectory() as td:
            p = write_yaml(td, SAMPLE_DOC)
            r = run_script("generate", p)
            self.assertIn("10.0.0.0/24", r.stdout)

    def test_empty_proxies(self):
        with tempfile.TemporaryDirectory() as td:
            p = write_yaml(td, {"metadata": {"id": "empty"}})
            r = run_script("generate", p)
            self.assertEqual(r.returncode, 0)
            self.assertIn("No active", r.stderr)

    def test_missing_file(self):
        r = run_script("generate", "/nonexistent.yaml")
        self.assertEqual(r.returncode, 2)

    def test_schema_example(self):
        r = run_script("generate", str(SCHEMA_DIR / "engagement.yaml"))
        self.assertEqual(r.returncode, 0)
        self.assertIn("socks5 127.0.0.1 1080", r.stdout)

    def test_guacamole_example(self):
        r = run_script("generate", str(SCHEMA_DIR / "engagement-guacamole-example.yaml"))
        self.assertEqual(r.returncode, 0)
        self.assertIn("socks5 127.0.0.1 1080", r.stdout)


class TestCheck(unittest.TestCase):
    def test_check_no_config(self):
        with tempfile.TemporaryDirectory() as td:
            p = write_yaml(td, SAMPLE_DOC)
            r = run_script("check", p)
            self.assertEqual(r.returncode, 1)
            self.assertIn("MISMATCH", r.stdout)

    def test_check_empty_expected_no_config(self):
        with tempfile.TemporaryDirectory() as td:
            p = write_yaml(td, {"metadata": {"id": "empty"}})
            r = run_script("check", p)
            self.assertEqual(r.returncode, 0)


class TestUsage(unittest.TestCase):
    def test_no_args(self):
        r = run_script()
        self.assertEqual(r.returncode, 2)

    def test_help(self):
        r = run_script("--help")
        self.assertIn("proxychains", r.stdout.lower())


if __name__ == "__main__":
    unittest.main()
