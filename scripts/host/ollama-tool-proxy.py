#!/usr/bin/env python3
"""Proxy that adds structured tool_calls to Ollama responses.

Qwen2.5-Coder on Ollama outputs tool calls as JSON in content text,
ignoring <tool_call> XML tags. This proxy intercepts OpenAI-compatible
responses and moves detected tool call JSON into the tool_calls array.

Listens on :8100, forwards to Ollama on :11434.
"""
import json
import re
import sys
from http.server import HTTPServer, BaseHTTPRequestHandler
from urllib.request import Request, urlopen
from urllib.error import URLError

OLLAMA_URL = "http://localhost:11434"
PROXY_PORT = 8100

TOOL_CALL_PATTERNS = [
    re.compile(r'```(?:json)?\s*(\{[^`]*?"(?:name|tool)"[^`]*?"(?:arguments|parameters)"[^`]*?\})\s*```', re.DOTALL),
    re.compile(r'<tool_call>\s*(\{.*?\})\s*</tool_call>', re.DOTALL),
    re.compile(r'<tools>\s*(\{.*?\})\s*</tools>', re.DOTALL),
    re.compile(r'^(\{[^{]*?"(?:name|tool)"[^}]*?"(?:arguments|parameters)"[^}]*?\})$', re.MULTILINE | re.DOTALL),
]


def extract_tool_calls(content):
    """Extract tool call JSON from content text, return (tool_calls, cleaned_content)."""
    tool_calls = []
    cleaned = content

    for pattern in TOOL_CALL_PATTERNS:
        for match in pattern.finditer(content):
            try:
                raw = match.group(1).strip()
                call = json.loads(raw)
                name = call.get("name") or call.get("tool", "")
                args = call.get("arguments") or call.get("parameters", {})
                if name:
                    tool_calls.append({
                        "id": f"call_{len(tool_calls)}",
                        "type": "function",
                        "function": {
                            "name": name,
                            "arguments": json.dumps(args) if isinstance(args, dict) else str(args),
                        },
                    })
                    cleaned = cleaned.replace(match.group(0), "").strip()
            except (json.JSONDecodeError, AttributeError):
                continue

        if tool_calls:
            break

    return tool_calls, cleaned


class ProxyHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        sys.stderr.write(f"[proxy] {fmt % args}\n")

    def do_GET(self):
        self._proxy("GET")

    def do_POST(self):
        self._proxy("POST")

    def _proxy(self, method):
        url = f"{OLLAMA_URL}{self.path}"
        body = None
        if method == "POST":
            length = int(self.headers.get("Content-Length", 0))
            body = self.rfile.read(length) if length else None

        req = Request(url, data=body, method=method)
        req.add_header("Content-Type", "application/json")

        try:
            with urlopen(req, timeout=300) as resp:
                data = resp.read()
                status = resp.status
                content_type = resp.headers.get("Content-Type", "application/json")
        except URLError as e:
            self.send_error(502, f"Ollama unreachable: {e}")
            return

        is_chat = "/v1/chat/completions" in self.path and method == "POST"
        has_tools = False
        if is_chat and body:
            try:
                req_body = json.loads(body)
                has_tools = bool(req_body.get("tools"))
            except json.JSONDecodeError:
                pass

        if is_chat and has_tools:
            try:
                resp_json = json.loads(data)
                for choice in resp_json.get("choices", []):
                    msg = choice.get("message", {})
                    content = msg.get("content", "")
                    existing_calls = msg.get("tool_calls")

                    if content and not existing_calls:
                        tool_calls, cleaned = extract_tool_calls(content)
                        if tool_calls:
                            msg["tool_calls"] = tool_calls
                            msg["content"] = cleaned or None
                            choice["finish_reason"] = "tool_calls"
                            self.log_message(
                                "Extracted %d tool call(s) from content",
                                len(tool_calls),
                            )

                data = json.dumps(resp_json).encode()
            except (json.JSONDecodeError, KeyError):
                pass

        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", len(data))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else PROXY_PORT
    server = HTTPServer(("127.0.0.1", port), ProxyHandler)
    print(f"Tool-call proxy listening on 127.0.0.1:{port} -> {OLLAMA_URL}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    server.server_close()
