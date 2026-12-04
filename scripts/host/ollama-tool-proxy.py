#!/usr/bin/env python3
"""SSE-aware proxy that adds structured tool_calls to Ollama responses.

Qwen2.5-Coder on Ollama outputs tool calls as JSON in content text,
ignoring <tool_call> XML tags. This proxy intercepts OpenAI-compatible
responses, detects tool calls in streamed content, and re-emits them
as structured tool_calls in SSE delta format.

Listens on :8100, forwards to Ollama on :11434.
"""
import asyncio
import json
import logging
import re
import sys
from collections import Counter

from aiohttp import ClientSession, ClientTimeout, web

OLLAMA_URL = "http://localhost:11434"
PROXY_PORT = 8100
OLLAMA_TIMEOUT = ClientTimeout(total=600, sock_read=300)

log = logging.getLogger("proxy")

_FENCE_RE = re.compile(r"```(?:json)?\s*(.*?)\s*```", re.DOTALL)
_TAG_RE = re.compile(
    r"<(?:tool_call|tools|function-calls)>\s*(.*?)\s*</(?:tool_call|tools|function-calls)>",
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
    req_model = ""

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
                body = json.dumps(req_body).encode()
                has_tools = False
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
        if is_streaming and is_chat:
            if has_tools:
                return await _handle_stream_with_tools(request, resp, req_model)
            return await _handle_stream_passthrough(request, resp)

        data = await resp.read()

        if is_chat and has_tools:
            data = _process_non_streaming(data)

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

async def _handle_stream_with_tools(request, upstream, req_model):
    """Buffer SSE content, detect tool calls, re-emit accordingly."""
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

    tool_calls, cleaned = extract_tool_calls(accumulated_content) if accumulated_content else ([], "")

    out = web.StreamResponse(
        status=200,
        headers={
            "Content-Type": "text/event-stream",
            "Cache-Control": "no-cache",
        },
    )
    await out.prepare(request)

    if tool_calls:
        log.info("Extracted %d tool call(s) from streamed content", len(tool_calls))
        chat_id = chat_id or f"chatcmpl-proxy-{_call_counter}"
        await _emit_tool_calls(out, chat_id, model, tool_calls)
    else:
        for line in buffered_raw:
            await out.write(f"{line}\n\n".encode())

    await out.write_eof()
    return out


# ---------------------------------------------------------------------------
# Non-streaming tool call extraction
# ---------------------------------------------------------------------------

def _process_non_streaming(data):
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
        return json.dumps(resp_json).encode()
    except (json.JSONDecodeError, KeyError):
        return data


# ---------------------------------------------------------------------------
# App lifecycle
# ---------------------------------------------------------------------------

async def _on_startup(app):
    app["client"] = ClientSession(timeout=OLLAMA_TIMEOUT)


async def _on_cleanup(app):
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
    app.router.add_route("*", "/{path_info:.*}", handle_request)

    log.info("SSE tool-call proxy on 127.0.0.1:%d -> %s", port, OLLAMA_URL)
    web.run_app(app, host="127.0.0.1", port=port, print=None)


if __name__ == "__main__":
    main()
