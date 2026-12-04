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

_FENCE_RE = re.compile(r'```(?:json)?\s*(.*?)\s*```', re.DOTALL)
_TAG_RE = re.compile(r'<(?:tool_call|tools)>\s*(.*?)\s*</(?:tool_call|tools)>', re.DOTALL)
_call_counter = 0


def _next_call_id():
    global _call_counter
    _call_counter += 1
    return f"call_{_call_counter}"


def _try_parse_tool_call(text):
    """Try to parse text as a tool call JSON object."""
    try:
        obj = json.loads(text)
        name = obj.get("name") or obj.get("tool", "")
        args = obj.get("arguments") or obj.get("parameters", {})
        if name:
            return {
                "id": _next_call_id(),
                "type": "function",
                "function": {
                    "name": name,
                    "arguments": json.dumps(args) if isinstance(args, dict) else str(args),
                },
            }
    except (json.JSONDecodeError, AttributeError):
        pass
    return None


def _find_json_objects(text):
    """Find complete JSON objects using brace counting."""
    results = []
    i = 0
    while i < len(text):
        if text[i] == '{':
            depth = 0
            start = i
            in_string = False
            escape = False
            for j in range(i, len(text)):
                c = text[j]
                if escape:
                    escape = False
                    continue
                if c == '\\' and in_string:
                    escape = True
                    continue
                if c == '"' and not escape:
                    in_string = not in_string
                    continue
                if not in_string:
                    if c == '{':
                        depth += 1
                    elif c == '}':
                        depth -= 1
                        if depth == 0:
                            results.append((text[start:j+1], start, j+1))
                            i = j + 1
                            break
            else:
                i += 1
        else:
            i += 1
    return results


def extract_tool_calls(content):
    """Extract tool call JSON from content text, return (tool_calls, cleaned_content)."""
    tool_calls = []
    cleaned = content

    for match in _FENCE_RE.finditer(content):
        call = _try_parse_tool_call(match.group(1).strip())
        if call:
            tool_calls.append(call)
            cleaned = cleaned.replace(match.group(0), "").strip()

    if tool_calls:
        return tool_calls, cleaned

    for match in _TAG_RE.finditer(content):
        call = _try_parse_tool_call(match.group(1).strip())
        if call:
            tool_calls.append(call)
            cleaned = cleaned.replace(match.group(0), "").strip()

    if tool_calls:
        return tool_calls, cleaned

    for obj_str, start, end in _find_json_objects(content):
        call = _try_parse_tool_call(obj_str)
        if call:
            tool_calls.append(call)
            cleaned = cleaned.replace(content[start:end], "").strip()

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
