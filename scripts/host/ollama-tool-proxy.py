#!/usr/bin/env python3
"""SSE-aware proxy with MCP bridge and harness gate enforcement.

Intercepts OpenAI-compatible responses, detects tool calls in streamed
content, re-emits them as structured tool_calls in SSE delta format.
Connects as MCP client to priority servers, injects tool schemas, and
executes mcp__* tool calls directly.

Harness gate layer (Phase 3): mode-aware tool deny enforcement, secret
scanning on arguments, and JSONL audit trail. Mode set via HTTP endpoint
or ~/.harness/active-mode file. Deny patterns from harness/modes/<mode>/tools.yaml.

Listens on :8100, forwards to Ollama on :11434.

Requires: aiohttp, mcp  (mcp-servers/.venv has both)
Run via:  mcp-servers/.venv/bin/python3 scripts/host/ollama-tool-proxy.py
"""
import asyncio
import json
import logging
import os
import re
import sys
from collections import Counter
from contextlib import AsyncExitStack
import fnmatch
import hashlib
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

from aiohttp import ClientSession, ClientTimeout, web

try:
    from mcp import ClientSession as MCPClientSession, StdioServerParameters
    from mcp.client.stdio import stdio_client

    HAS_MCP = True
except ImportError:
    HAS_MCP = False

OLLAMA_URL = "http://localhost:11434"
PROXY_PORT = 8100
OLLAMA_TIMEOUT = ClientTimeout(total=600, sock_read=300)

MCP_MAX_TURNS = 5
MCP_CALL_TIMEOUT = timedelta(seconds=60)
PRIORITY_SERVERS = ["obsidian-mcp", "tuoni-mcp", "range-intel", "outline-readonly"]
MCP_CONFIG = os.environ.get(
    "MCP_CONFIG",
    str(Path(__file__).resolve().parent.parent.parent / ".mcp.json"),
)
TOOL_FILTER_CONFIG = str(Path(__file__).resolve().parent / "mcp-bridge-tools.json")

HARNESS_DIR = Path.home() / ".harness"
AUDIT_DIR = HARNESS_DIR / "audit"
HARNESS_MODES_DIR = Path(__file__).resolve().parent.parent.parent / "harness" / "modes"
SECRET_PATTERNS_FILE = Path(__file__).resolve().parent / "secret-patterns.yaml"

log = logging.getLogger("proxy")

_FENCE_RE = re.compile(r"```(?:json)?\s*(.*?)\s*```", re.DOTALL)
_TAG_RE = re.compile(
    r"<(?:tool_call|tools|function-calls|call)>\s*(.*?)\s*</(?:tool_call|tools|function-calls|call)>",
    re.DOTALL,
)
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
        if text[i] == "{":
            depth = 0
            start = i
            in_string = False
            escape = False
            for j in range(i, len(text)):
                c = text[j]
                if escape:
                    escape = False
                    continue
                if c == "\\" and in_string:
                    escape = True
                    continue
                if c == '"' and not escape:
                    in_string = not in_string
                    continue
                if not in_string:
                    if c == "{":
                        depth += 1
                    elif c == "}":
                        depth -= 1
                        if depth == 0:
                            results.append((text[start : j + 1], start, j + 1))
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


# ---------------------------------------------------------------------------
# SSE helpers
# ---------------------------------------------------------------------------


def _build_chunk(chat_id, model, delta, finish_reason=None):
    """Build an SSE chunk in OpenAI chat.completion.chunk format."""
    return {
        "id": chat_id,
        "object": "chat.completion.chunk",
        "model": model,
        "choices": [
            {
                "index": 0,
                "delta": delta,
                "finish_reason": finish_reason,
            }
        ],
    }


def _sse_encode(data):
    """Encode a dict or string as an SSE data frame."""
    payload = json.dumps(data) if isinstance(data, dict) else data
    return f"data: {payload}\n\n".encode()


async def _emit_tool_calls(response, chat_id, model, tool_calls):
    """Emit extracted tool calls as SSE delta chunks."""
    for idx, tc in enumerate(tool_calls):
        first = _build_chunk(
            chat_id,
            model,
            {
                "tool_calls": [
                    {
                        "index": idx,
                        "id": tc["id"],
                        "type": "function",
                        "function": {
                            "name": tc["function"]["name"],
                            "arguments": "",
                        },
                    }
                ]
            },
        )
        await response.write(_sse_encode(first))

        args = tc["function"]["arguments"]
        step = 120
        for pos in range(0, len(args), step):
            arg_chunk = _build_chunk(
                chat_id,
                model,
                {
                    "tool_calls": [
                        {
                            "index": idx,
                            "function": {"arguments": args[pos : pos + step]},
                        }
                    ]
                },
            )
            await response.write(_sse_encode(arg_chunk))

    done = _build_chunk(chat_id, model, {}, finish_reason="tool_calls")
    await response.write(_sse_encode(done))
    await response.write(b"data: [DONE]\n\n")


async def _emit_text_sse(response, chat_id, model, content):
    """Emit a text response as SSE delta chunks."""
    await response.write(
        _sse_encode(_build_chunk(chat_id, model, {"role": "assistant"}))
    )
    step = 120
    for pos in range(0, max(len(content), 1), step):
        piece = content[pos : pos + step]
        if piece:
            await response.write(
                _sse_encode(_build_chunk(chat_id, model, {"content": piece}))
            )
    await response.write(
        _sse_encode(_build_chunk(chat_id, model, {}, finish_reason="stop"))
    )
    await response.write(b"data: [DONE]\n\n")


# ---------------------------------------------------------------------------
# Non-streaming to SSE conversion (MCP force-sync path)
# ---------------------------------------------------------------------------


async def _convert_to_sse(request, data, req_model):
    """Convert non-streaming response to SSE for clients that sent stream:true."""
    out = web.StreamResponse(
        status=200,
        headers={
            "Content-Type": "text/event-stream",
            "Cache-Control": "no-cache",
        },
    )
    await out.prepare(request)

    try:
        resp_json = json.loads(data)
    except (json.JSONDecodeError, TypeError):
        await out.write(_sse_encode({"error": "proxy decode error"}))
        await out.write(b"data: [DONE]\n\n")
        await out.write_eof()
        return out

    chat_id = resp_json.get("id", f"chatcmpl-proxy-{_call_counter}")
    model = resp_json.get("model", req_model)
    msg = resp_json.get("choices", [{}])[0].get("message", {})
    content = msg.get("content", "") or ""
    tool_calls = msg.get("tool_calls", [])

    if tool_calls:
        await _emit_tool_calls(out, chat_id, model, tool_calls)
    else:
        await _emit_text_sse(out, chat_id, model, content)

    log.info("Force-sync SSE: %d chars, %d tool_calls", len(content), len(tool_calls))
    await out.write_eof()
    return out


# ---------------------------------------------------------------------------
# MCP Bridge
# ---------------------------------------------------------------------------


class MCPBridge:
    """Connect to MCP servers as stdio clients, serve tool schemas and calls."""

    def __init__(self):
        self._exit_stack = None
        self._sessions = {}
        self._tools = {}
        self._schemas = []
        self._tool_filter = {}

    async def start(self, config_path):
        if not HAS_MCP:
            log.warning("MCP SDK not installed — bridge disabled")
            return
        try:
            with open(config_path) as f:
                config = json.load(f)
        except (FileNotFoundError, json.JSONDecodeError) as e:
            log.warning("MCP config %s: %s — bridge disabled", config_path, e)
            return

        try:
            with open(TOOL_FILTER_CONFIG) as f:
                self._tool_filter = json.load(f)
            log.info("Tool filter: %s", {k: len(v) for k, v in self._tool_filter.items()})
        except (FileNotFoundError, json.JSONDecodeError) as e:
            log.warning("Tool filter %s: %s — all tools exposed", TOOL_FILTER_CONFIG, e)

        servers = config.get("mcpServers", {})
        self._exit_stack = AsyncExitStack()
        await self._exit_stack.__aenter__()

        for name in PRIORITY_SERVERS:
            if name not in servers:
                log.info("MCP %s: not in config, skipped", name)
                continue
            try:
                await self._connect(name, servers[name])
            except Exception as e:
                log.warning("MCP %s: %s", name, e)

        total = len(self._tools)
        exposed = len(self._schemas)
        if total:
            log.info(
                "MCP bridge: %d/%d tools exposed/total from %d server(s)",
                exposed, total, len(self._sessions),
            )
        else:
            log.warning("MCP bridge: no tools loaded")

    async def _connect(self, name, config):
        params = StdioServerParameters(
            command=config["command"],
            args=config.get("args", []),
            env=config.get("env"),
            cwd=config.get("cwd"),
        )
        read, write = await self._exit_stack.enter_async_context(
            stdio_client(params)
        )
        session = await self._exit_stack.enter_async_context(
            MCPClientSession(read, write)
        )
        await session.initialize()

        result = await session.list_tools()
        allowed = set(self._tool_filter.get(name, []))
        exposed = 0
        for tool in result.tools:
            full_name = f"mcp__{name}__{tool.name}"
            self._tools[full_name] = {
                "session": session,
                "original_name": tool.name,
            }
            if not allowed or tool.name in allowed:
                schema = {
                    "type": "function",
                    "function": {
                        "name": full_name,
                        "description": tool.description or "",
                        "parameters": tool.inputSchema
                        or {"type": "object", "properties": {}},
                    },
                }
                self._schemas.append(schema)
                exposed += 1

        self._sessions[name] = session
        log.info("MCP %s: %d/%d tools (exposed/total)", name, exposed, len(result.tools))

    @property
    def tool_schemas(self):
        return self._schemas

    def is_mcp_call(self, name):
        return name in self._tools

    def has_mcp_calls(self, tool_calls):
        return any(
            self.is_mcp_call(tc.get("function", {}).get("name", ""))
            for tc in tool_calls
        )

    async def call_tool(self, name, arguments):
        info = self._tools.get(name)
        if not info:
            return f"Error: unknown MCP tool {name}"
        try:
            result = await info["session"].call_tool(
                info["original_name"],
                arguments,
                read_timeout_seconds=MCP_CALL_TIMEOUT,
            )
            parts = []
            for block in result.content:
                if hasattr(block, "text"):
                    parts.append(block.text)
                elif hasattr(block, "data"):
                    parts.append(str(block.data))
                else:
                    parts.append(str(block))
            text = "\n".join(parts)
            return f"Error: {text}" if result.isError else text
        except Exception as e:
            log.error("MCP %s: %s", name, e)
            return f"Error: {name} — {e}"

    async def stop(self):
        if self._exit_stack:
            try:
                await self._exit_stack.aclose()
            except Exception as e:
                log.warning("MCP bridge cleanup: %s", e)


# ---------------------------------------------------------------------------
# MCP loop helpers
# ---------------------------------------------------------------------------


async def _query_ollama(http_session, messages, tools, model):
    """Non-streaming Ollama request with tool call extraction."""
    body = json.dumps(
        {"model": model, "messages": messages, "tools": tools, "stream": False}
    )
    try:
        resp = await http_session.post(
            f"{OLLAMA_URL}/v1/chat/completions",
            data=body,
            headers={"Content-Type": "application/json"},
        )
        data = await resp.read()
        resp_json = json.loads(data)
    except Exception as e:
        log.error("Ollama query: %s", e)
        return {
            "choices": [
                {
                    "message": {"content": f"Ollama error: {e}"},
                    "finish_reason": "stop",
                }
            ]
        }

    for choice in resp_json.get("choices", []):
        msg = choice.get("message", {})
        content = msg.get("content", "")
        if content and not msg.get("tool_calls"):
            extracted, cleaned = extract_tool_calls(content)
            if extracted:
                msg["tool_calls"] = extracted
                msg["content"] = cleaned or None
                choice["finish_reason"] = "tool_calls"
    return resp_json


async def _run_mcp_loop(
    http_session, bridge, messages, tools, model, tool_calls, content
):
    """Execute MCP calls in internal loop until text or max turns."""
    collected_results = []
    pending_client_calls = []
    for turn in range(MCP_MAX_TURNS):
        mcp_calls = [
            tc
            for tc in tool_calls
            if bridge.is_mcp_call(tc.get("function", {}).get("name", ""))
        ]
        non_mcp_calls = [
            tc
            for tc in tool_calls
            if not bridge.is_mcp_call(tc.get("function", {}).get("name", ""))
        ]

        if non_mcp_calls:
            pending_client_calls = non_mcp_calls

        if not mcp_calls:
            return content, pending_client_calls

        assistant_msg = {"role": "assistant", "tool_calls": mcp_calls}
        if content:
            assistant_msg["content"] = content
        messages.append(assistant_msg)

        active_mode = _read_active_mode()
        for tc in mcp_calls:
            fn = tc.get("function", {})
            args_raw = fn.get("arguments", "{}")
            try:
                args = json.loads(args_raw) if isinstance(args_raw, str) else (args_raw or {})
            except (json.JSONDecodeError, TypeError):
                args = {}
            if not isinstance(args, dict):
                args = {}
            allowed, err = await enforce_tool_policy(fn["name"], args, active_mode)
            if not allowed:
                result_text = f"Error: {err}"
                log.warning("DENY %s: %s", fn["name"], err)
            else:
                t0 = time.monotonic()
                result_text = await bridge.call_tool(fn["name"], args)
                latency = int((time.monotonic() - t0) * 1000)
                _audit_log(active_mode, fn["name"], "allow",
                           latency_ms=latency, args_hash=_args_hash(args))
            collected_results.append(f"[{fn['name']}]: {result_text[:500]}")
            messages.append(
                {
                    "role": "tool",
                    "tool_call_id": tc.get("id", _next_call_id()),
                    "content": result_text,
                }
            )

        log.info("MCP turn %d: %d call(s)", turn + 1, len(mcp_calls))

        if turn == MCP_MAX_TURNS - 2:
            tools = []

        resp_json = await _query_ollama(http_session, messages, tools, model)
        msg = resp_json.get("choices", [{}])[0].get("message", {})
        content = msg.get("content", "") or ""
        tool_calls = msg.get("tool_calls", [])

        if not tool_calls:
            return content, pending_client_calls

    log.warning("MCP loop max turns (%d)", MCP_MAX_TURNS)
    summary = content or ""
    if collected_results:
        summary += "\n\nMCP results collected:\n" + "\n".join(collected_results)
    return summary or "MCP loop exhausted with no text output.", pending_client_calls


# ---------------------------------------------------------------------------
# Loop detection
# ---------------------------------------------------------------------------


def _detect_loop(messages, threshold=3):
    """Check if conversation shows repeated identical tool calls."""
    if len(messages) < 6:
        return False
    recent_calls = []
    for msg in messages[-6:]:
        if msg.get("role") == "assistant" and msg.get("tool_calls"):
            for tc in msg["tool_calls"]:
                fn = tc.get("function", {})
                recent_calls.append(f"{fn.get('name')}:{fn.get('arguments')}")
    if len(recent_calls) >= threshold:
        counts = Counter(recent_calls)
        if counts.most_common(1)[0][1] >= threshold:
            return True
    return False


# ---------------------------------------------------------------------------
# Harness gate: mode state, tool deny, secret scanning, audit
# ---------------------------------------------------------------------------


def _read_active_mode():
    try:
        return (HARNESS_DIR / "active-mode").read_text().strip() or "base"
    except (FileNotFoundError, PermissionError):
        return "base"


def _write_active_mode(mode):
    HARNESS_DIR.mkdir(parents=True, exist_ok=True)
    (HARNESS_DIR / "active-mode").write_text(mode + "\n")


def _parse_tools_deny(path):
    """Parse deny patterns from tools.yaml without PyYAML."""
    patterns = []
    in_deny = False
    try:
        with open(path) as f:
            for line in f:
                stripped = line.strip()
                if not stripped or stripped.startswith("#"):
                    continue
                if stripped.startswith("deny:"):
                    in_deny = stripped != "deny: []"
                    continue
                if in_deny and stripped.startswith("- "):
                    val = stripped[2:].strip().strip('"').strip("'")
                    if val:
                        patterns.append(val)
                elif not stripped.startswith("- "):
                    in_deny = False
    except FileNotFoundError:
        pass
    return patterns


def _load_deny_patterns(mode):
    return _parse_tools_deny(HARNESS_MODES_DIR / mode / "tools.yaml")


_secret_re_cache = None


def _load_secret_patterns():
    patterns = []
    current_name = None
    try:
        with open(SECRET_PATTERNS_FILE) as f:
            for line in f:
                stripped = line.strip()
                if not stripped or stripped.startswith("#"):
                    continue
                if stripped.startswith("- name:"):
                    current_name = stripped.split(":", 1)[1].strip().strip('"').strip("'")
                elif stripped.startswith("name:"):
                    current_name = stripped.split(":", 1)[1].strip().strip('"').strip("'")
                elif stripped.startswith("pattern:"):
                    pat = stripped.split(":", 1)[1].strip().strip('"').strip("'")
                    if pat:
                        try:
                            patterns.append((current_name or "unnamed", re.compile(pat)))
                        except re.error as e:
                            log.warning("Bad secret pattern %s: %s", current_name, e)
                    current_name = None
    except FileNotFoundError:
        log.info("No secret patterns at %s", SECRET_PATTERNS_FILE)
    return patterns


def _scan_secrets(text):
    global _secret_re_cache
    if _secret_re_cache is None:
        _secret_re_cache = _load_secret_patterns()
    for name, regex in _secret_re_cache:
        if regex.search(text):
            return name
    return None


def _args_hash(arguments):
    text = json.dumps(arguments, sort_keys=True) if isinstance(arguments, dict) else str(arguments)
    return hashlib.sha256(text.encode()).hexdigest()[:16]


def _audit_log(mode, tool, action, latency_ms=None, reason=None, args_hash=None):
    try:
        AUDIT_DIR.mkdir(parents=True, exist_ok=True)
        today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
        entry = {"ts": datetime.now(timezone.utc).isoformat(), "mode": mode,
                 "tool": tool, "action": action}
        if latency_ms is not None:
            entry["latency_ms"] = latency_ms
        if reason:
            entry["reason"] = reason
        if args_hash:
            entry["args_hash"] = args_hash
        with open(AUDIT_DIR / f"tool-calls-{today}.jsonl", "a") as f:
            f.write(json.dumps(entry) + "\n")
    except OSError as e:
        log.warning("Audit log write failed: %s", e)


async def enforce_tool_policy(tool_name, arguments, mode):
    """Check deny list and scan secrets. Returns (allowed, error_msg)."""
    args_h = _args_hash(arguments)
    for pattern in _load_deny_patterns(mode):
        if fnmatch.fnmatch(tool_name, pattern):
            _audit_log(mode, tool_name, "deny", reason=f"pattern: {pattern}",
                       args_hash=args_h)
            return False, f"Tool '{tool_name}' denied by mode '{mode}' (pattern: {pattern})"
    args_str = json.dumps(arguments, sort_keys=True) if isinstance(arguments, dict) else str(arguments)
    hit = _scan_secrets(args_str)
    if hit:
        _audit_log(mode, tool_name, "secret_blocked", reason=f"secret: {hit}",
                   args_hash=args_h)
        return False, "Tool call blocked: potential secret detected in arguments"
    return True, None


async def handle_mode_get(request):
    return web.json_response({"mode": _read_active_mode()})


async def handle_mode_set(request):
    try:
        body = await request.json()
        mode = body.get("mode", "").strip()
    except (json.JSONDecodeError, ValueError):
        return web.json_response({"error": "JSON body with 'mode' key required"}, status=400)
    if not mode:
        return web.json_response({"error": "mode must not be empty"}, status=400)
    if not (HARNESS_MODES_DIR / mode).is_dir():
        return web.json_response({"error": f"unknown mode: {mode}"}, status=400)
    _write_active_mode(mode)
    log.info("Mode set: %s", mode)
    return web.json_response({"mode": mode, "status": "ok"})


# ---------------------------------------------------------------------------
# Request handler
# ---------------------------------------------------------------------------


async def handle_request(request):
    path = request.path
    method = request.method
    url = f"{OLLAMA_URL}{path}"

    body = await request.read() if method == "POST" else None

    is_chat = "/v1/chat/completions" in path and method == "POST"
    is_streaming = False
    has_tools = False
    mcp_injected = False
    req_model = ""
    req_body = None

    if is_chat and body:
        try:
            req_body = json.loads(body)
            is_streaming = bool(req_body.get("stream"))
            has_tools = bool(req_body.get("tools"))
            req_model = req_body.get("model", "")

            if has_tools and _detect_loop(req_body.get("messages", [])):
                log.warning("Loop detected — stripping tools to force text response")
                del req_body["tools"]
                req_body.pop("tool_choice", None)
                has_tools = False

            client_tools = len(req_body.get("tools", []))
            bridge = request.app.get("mcp_bridge")
            if bridge and bridge.tool_schemas:
                existing = req_body.get("tools", [])
                req_body["tools"] = existing + list(bridge.tool_schemas)
                has_tools = True
                mcp_injected = True
                if is_streaming:
                    req_body["stream"] = False

            body = json.dumps(req_body).encode()
            log.info(
                "REQ model=%s stream=%s client_tools=%d mcp_tools=%d total=%d%s",
                req_model,
                is_streaming,
                client_tools,
                len(bridge.tool_schemas) if bridge and bridge.tool_schemas else 0,
                len(req_body.get("tools", [])),
                " (forced non-stream)" if mcp_injected and is_streaming else "",
            )
        except json.JSONDecodeError:
            pass

    session: ClientSession = request.app["client"]

    try:
        headers = {"Content-Type": "application/json"}
        resp = await session.request(method, url, data=body, headers=headers)
    except Exception as exc:
        log.error("Ollama unreachable: %s", exc)
        return web.json_response({"error": f"Ollama unreachable: {exc}"}, status=502)

    async with resp:
        if is_streaming and is_chat and not mcp_injected:
            if has_tools:
                return await _handle_stream_with_tools(
                    request, resp, req_model, req_body
                )
            return await _handle_stream_passthrough(request, resp)

        if is_streaming and mcp_injected:
            out = web.StreamResponse(
                status=200,
                headers={
                    "Content-Type": "text/event-stream",
                    "Cache-Control": "no-cache",
                },
            )
            await out.prepare(request)
            chat_id = f"chatcmpl-proxy-{_call_counter}"
            await out.write(
                _sse_encode(_build_chunk(chat_id, req_model, {"role": "assistant"}))
            )

            data = await resp.read()
            if is_chat and has_tools:
                data = await _process_non_streaming(request, data, req_body, req_model)

            try:
                resp_json = json.loads(data)
                msg = resp_json.get("choices", [{}])[0].get("message", {})
                content = msg.get("content", "") or ""
                tool_calls = msg.get("tool_calls", [])
            except (json.JSONDecodeError, KeyError):
                content = data.decode("utf-8", errors="replace") if isinstance(data, bytes) else str(data)
                tool_calls = []

            if tool_calls:
                if content:
                    step = 120
                    for pos in range(0, len(content), step):
                        piece = content[pos : pos + step]
                        if piece:
                            await out.write(
                                _sse_encode(_build_chunk(chat_id, req_model, {"content": piece}))
                            )
                await _emit_tool_calls(out, chat_id, req_model, tool_calls)
            else:
                step = 120
                for pos in range(0, max(len(content), 1), step):
                    piece = content[pos : pos + step]
                    if piece:
                        await out.write(
                            _sse_encode(_build_chunk(chat_id, req_model, {"content": piece}))
                        )
                await out.write(
                    _sse_encode(_build_chunk(chat_id, req_model, {}, finish_reason="stop"))
                )
                await out.write(b"data: [DONE]\n\n")

            await out.write_eof()
            return out

        data = await resp.read()

        if is_chat and has_tools:
            data = await _process_non_streaming(request, data, req_body, req_model)

        out = web.Response(body=data, status=resp.status)
        out.headers["Content-Type"] = resp.headers.get(
            "Content-Type", "application/json"
        )
        return out


# ---------------------------------------------------------------------------
# Streaming: passthrough (no tools in request)
# ---------------------------------------------------------------------------


async def _handle_stream_passthrough(request, upstream):
    """Forward SSE bytes untouched."""
    out = web.StreamResponse(
        status=upstream.status,
        headers={
            "Content-Type": "text/event-stream",
            "Cache-Control": "no-cache",
        },
    )
    await out.prepare(request)
    async for chunk in upstream.content.iter_any():
        await out.write(chunk)
    await out.write_eof()
    return out


# ---------------------------------------------------------------------------
# Streaming: buffer-then-decide (tools present in request)
# ---------------------------------------------------------------------------


async def _handle_stream_with_tools(request, upstream, req_model, req_body=None):
    """Buffer SSE content, detect tool calls, run MCP loop if needed."""
    buffered_raw = []
    accumulated_content = ""
    chat_id = ""
    model = req_model

    buf = b""
    async for raw in upstream.content.iter_any():
        buf += raw
        while b"\n" in buf:
            line_bytes, buf = buf.split(b"\n", 1)
            line = line_bytes.decode("utf-8", errors="replace").rstrip("\r")

            if not line:
                continue

            buffered_raw.append(line)

            if not line.startswith("data: "):
                continue

            payload = line[6:]
            if payload == "[DONE]":
                continue

            try:
                obj = json.loads(payload)
            except json.JSONDecodeError:
                continue

            if not chat_id:
                chat_id = obj.get("id", "")
            if obj.get("model"):
                model = obj["model"]

            for choice in obj.get("choices", []):
                delta = choice.get("delta", {})
                accumulated_content += delta.get("content", "")

    if buf.strip():
        tail = buf.decode("utf-8", errors="replace").strip()
        if tail:
            buffered_raw.append(tail)

    tool_calls, cleaned = (
        extract_tool_calls(accumulated_content) if accumulated_content else ([], "")
    )

    # --- MCP interception ---
    mcp_handled = False
    bridge = request.app.get("mcp_bridge")
    if tool_calls and bridge and bridge.has_mcp_calls(tool_calls):
        messages = list(req_body.get("messages", [])) if req_body else []
        tools = req_body.get("tools", []) if req_body else []
        http_session = request.app["client"]
        final_content, final_tool_calls = await _run_mcp_loop(
            http_session, bridge, messages, tools, model, tool_calls, cleaned
        )
        tool_calls = final_tool_calls
        cleaned = final_content
        mcp_handled = True

    out = web.StreamResponse(
        status=200,
        headers={
            "Content-Type": "text/event-stream",
            "Cache-Control": "no-cache",
        },
    )
    await out.prepare(request)

    if tool_calls:
        log.info(
            "Extracted %d tool call(s)%s",
            len(tool_calls),
            " (MCP loop)" if mcp_handled else "",
        )
        chat_id = chat_id or f"chatcmpl-proxy-{_call_counter}"
        await _emit_tool_calls(out, chat_id, model, tool_calls)
    elif mcp_handled:
        chat_id = chat_id or f"chatcmpl-proxy-{_call_counter}"
        await _emit_text_sse(out, chat_id, model, cleaned)
    else:
        for line in buffered_raw:
            await out.write(f"{line}\n\n".encode())

    await out.write_eof()
    return out


# ---------------------------------------------------------------------------
# Non-streaming tool call extraction (with MCP support)
# ---------------------------------------------------------------------------


async def _process_non_streaming(request, data, req_body=None, req_model=""):
    try:
        resp_json = json.loads(data)
        for choice in resp_json.get("choices", []):
            msg = choice.get("message", {})
            content = msg.get("content", "")
            if content and not msg.get("tool_calls"):
                tool_calls, cleaned = extract_tool_calls(content)
                if tool_calls:
                    msg["tool_calls"] = tool_calls
                    msg["content"] = cleaned or None
                    choice["finish_reason"] = "tool_calls"
                    log.info("Extracted %d tool call(s) from content", len(tool_calls))

        bridge = request.app.get("mcp_bridge")
        if bridge:
            msg = resp_json.get("choices", [{}])[0].get("message", {})
            tc = msg.get("tool_calls", [])
            if tc and bridge.has_mcp_calls(tc):
                messages = list(req_body.get("messages", [])) if req_body else []
                tools = req_body.get("tools", []) if req_body else []
                http_session = request.app["client"]
                content = msg.get("content", "") or ""
                final_content, final_tc = await _run_mcp_loop(
                    http_session, bridge, messages, tools, req_model, tc, content
                )
                msg["content"] = final_content or None
                if final_tc:
                    msg["tool_calls"] = final_tc
                    resp_json["choices"][0]["finish_reason"] = "tool_calls"
                else:
                    msg.pop("tool_calls", None)
                    resp_json["choices"][0]["finish_reason"] = "stop"

        return json.dumps(resp_json).encode()
    except (json.JSONDecodeError, KeyError):
        return data


# ---------------------------------------------------------------------------
# App lifecycle
# ---------------------------------------------------------------------------


async def _on_startup(app):
    HARNESS_DIR.mkdir(parents=True, exist_ok=True)
    AUDIT_DIR.mkdir(parents=True, exist_ok=True)
    log.info("Harness gate: mode=%s, modes_dir=%s", _read_active_mode(), HARNESS_MODES_DIR)
    app["client"] = ClientSession(timeout=OLLAMA_TIMEOUT)
    bridge = MCPBridge()
    try:
        await bridge.start(MCP_CONFIG)
    except Exception as e:
        log.error("MCP bridge startup: %s", e)
    app["mcp_bridge"] = bridge


async def _on_cleanup(app):
    bridge = app.get("mcp_bridge")
    if bridge:
        await bridge.stop()
    await app["client"].close()


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else PROXY_PORT

    logging.basicConfig(
        level=logging.INFO,
        format="[proxy] %(message)s",
        stream=sys.stderr,
    )

    app = web.Application()
    app.on_startup.append(_on_startup)
    app.on_cleanup.append(_on_cleanup)
    app.router.add_get("/harness/mode", handle_mode_get)
    app.router.add_post("/harness/mode", handle_mode_set)
    app.router.add_route("*", "/{path_info:.*}", handle_request)

    log.info("SSE tool-call proxy on 127.0.0.1:%d -> %s", port, OLLAMA_URL)
    web.run_app(app, host="127.0.0.1", port=port, print=None)


if __name__ == "__main__":
    main()
