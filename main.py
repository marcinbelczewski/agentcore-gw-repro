import json
import os
import re
import sys
from typing import Any

import uvicorn
from mcp.server.fastmcp import FastMCP
from starlette.types import ASGIApp, Message, Receive, Scope, Send

import logging

logging.disable(logging.CRITICAL)

STRIP_MCP_SESSION_ID_ON_INITIALIZE = os.getenv("STRIP_MCP_SESSION_ID_ON_INITIALIZE", "").lower() in {
    "1",
    "true",
    "yes",
    "on",
}
MCP_SESSION_ID_HEX_PATTERN = re.compile(r"^[0-9a-fA-F]{32}$")
MCP_SESSION_ID_UUID_PATTERN = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)

mcp = FastMCP(
    "agentcore-gw-repro",
    host="0.0.0.0",
    port=8000,
    streamable_http_path="/mcp",
    json_response=True,
    stateless_http=False,
)


class DumpHTTPRequestMiddleware:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        body_chunks: list[bytes] = []
        more_body = True

        while more_body:
            message = await receive()
            if message["type"] != "http.request":
                break
            body_chunks.append(message.get("body", b""))
            more_body = message.get("more_body", False)

        body = b"".join(body_chunks)
        stripped_session_id_values: list[str] = []
        preserved_session_id_values: list[str] = []
        if STRIP_MCP_SESSION_ID_ON_INITIALIZE and self._is_initialize_request(body):
            original_headers = scope.get("headers", [])
            stripped_headers = []
            for name, value in original_headers:
                if name.lower() == b"mcp-session-id":
                    session_id = value.decode("latin-1")
                    if self._looks_like_valid_mcp_session_id(session_id):
                        preserved_session_id_values.append(session_id)
                        stripped_headers.append((name, value))
                    else:
                        stripped_session_id_values.append(session_id)
                else:
                    stripped_headers.append((name, value))
            if stripped_session_id_values:
                scope = dict(scope)
                scope["headers"] = stripped_headers

        should_log = not self._is_ping_request(body)

        if should_log:
            headers = self._dump_headers(scope.get("headers", []))

            request_dump: dict[str, Any] = {
                "type": "incoming_http_request",
                "method": scope.get("method"),
                "scheme": scope.get("scheme"),
                "path": scope.get("path"),
                "root_path": scope.get("root_path"),
                "raw_path": scope.get("raw_path", b"").decode("latin-1"),
                "query_string": scope.get("query_string", b"").decode("latin-1"),
                "http_version": scope.get("http_version"),
                "client": scope.get("client"),
                "server": scope.get("server"),
                "headers": headers,
                "body_bytes": len(body),
                "body": body.decode("utf-8", errors="replace"),
            }
            if stripped_session_id_values:
                request_dump["stripped_mcp_session_id_on_initialize"] = stripped_session_id_values
            if preserved_session_id_values:
                request_dump["preserved_mcp_session_id_on_initialize"] = preserved_session_id_values
            print(json.dumps(request_dump, separators=(",", ":"), default=str), file=sys.stdout, flush=True)

        already_replayed = False

        async def replay_receive() -> Message:
            nonlocal already_replayed
            if already_replayed:
                return {"type": "http.request", "body": b"", "more_body": False}
            already_replayed = True
            return {"type": "http.request", "body": body, "more_body": False}

        async def logging_send(message: Message) -> None:
            if message["type"] == "http.response.start":
                response_dump = {
                    "type": "outgoing_http_response_start",
                    "status": message.get("status"),
                    "headers": self._dump_headers(message.get("headers", [])),
                }
                print(json.dumps(response_dump, separators=(",", ":"), default=str), file=sys.stdout, flush=True)
            elif message["type"] == "http.response.body":
                body_chunk = message.get("body", b"")
                response_body_dump = {
                    "type": "outgoing_http_response_body",
                    "body_bytes": len(body_chunk),
                    "more_body": message.get("more_body", False),
                    "body": body_chunk.decode("utf-8", errors="replace"),
                }
                print(json.dumps(response_body_dump, separators=(",", ":"), default=str), file=sys.stdout, flush=True)
            await send(message)

        await self.app(scope, replay_receive, logging_send if should_log else send)

    @staticmethod
    def _dump_headers(raw_headers: list[tuple[bytes, bytes]]) -> list[list[str]]:
        sensitive_headers = {
            "authorization",
            "cookie",
            "proxy-authorization",
            "x-amz-security-token",
            "x-amzn-authorization",
        }
        headers: list[list[str]] = []
        for name, value in raw_headers:
            header_name = name.decode("latin-1")
            header_value = value.decode("latin-1")
            if header_name.lower() in sensitive_headers:
                header_value = "<redacted>"
            headers.append([header_name, header_value])
        return headers

    @staticmethod
    def _looks_like_valid_mcp_session_id(session_id: str) -> bool:
        # FastMCP currently emits UUID4-style values as 32 hex characters; accept
        # canonical hyphenated UUIDs too, to avoid stripping legitimate sessions if
        # the server/session implementation changes representation.
        return bool(
            MCP_SESSION_ID_HEX_PATTERN.fullmatch(session_id)
            or MCP_SESSION_ID_UUID_PATTERN.fullmatch(session_id)
        )

    @staticmethod
    def _is_initialize_request(body: bytes) -> bool:
        try:
            payload = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            return False

        return isinstance(payload, dict) and payload.get("method") == "initialize"

    @staticmethod
    def _is_ping_request(body: bytes) -> bool:
        try:
            payload = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            return False

        if isinstance(payload, dict):
            return payload.get("method") == "ping"

        if isinstance(payload, list):
            return bool(payload) and all(
                isinstance(item, dict) and item.get("method") == "ping"
                for item in payload
            )

        return False


@mcp.tool()
def add(a: int, b: int) -> int:
    return a + b


if __name__ == "__main__":
    app = mcp.streamable_http_app()
    app.add_middleware(DumpHTTPRequestMiddleware)
    uvicorn.run(
        app,
        host=mcp.settings.host,
        port=mcp.settings.port,
        log_level="critical",
        log_config=None,
        access_log=False,
    )
