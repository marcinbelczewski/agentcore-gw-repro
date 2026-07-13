import base64
import json
import os
import time
import urllib.parse
import urllib.request
from collections.abc import Generator

import httpx
import pytest
from mcp import ClientSession, Implementation
from mcp.client.streamable_http import create_mcp_http_client, streamable_http_client
from sigv4 import SigV4HTTPXAuthz


class CognitoClientCredentialsHTTPXAuth(httpx.Auth):
    def __init__(self) -> None:
        self.token_url = _required_env("COGNITO_TOKEN_URL")
        self.client_id = _required_env("COGNITO_CLIENT_ID")
        self.client_secret = _required_env("COGNITO_CLIENT_SECRET")
        self.scope = _required_env("COGNITO_SCOPE")
        self._token: str | None = None
        self._token_expires_at = 0.0

    def _get_access_token(self) -> str:
        now = time.time()
        if self._token and now < self._token_expires_at - 60:
            return self._token

        body = urllib.parse.urlencode(
            {
                "grant_type": "client_credentials",
                "scope": self.scope,
            }
        ).encode("utf-8")
        basic_token = base64.b64encode(
            f"{self.client_id}:{self.client_secret}".encode("utf-8")
        ).decode("ascii")
        request = urllib.request.Request(
            self.token_url,
            data=body,
            headers={
                "Authorization": f"Basic {basic_token}",
                "Content-Type": "application/x-www-form-urlencoded",
                "Accept": "application/json",
            },
            method="POST",
        )

        with urllib.request.urlopen(request, timeout=10) as response:
            payload = json.loads(response.read().decode("utf-8"))

        self._token = payload["access_token"]
        self._token_expires_at = now + int(payload.get("expires_in", 300))
        return self._token

    def auth_flow(self, request: httpx.Request) -> Generator[httpx.Request, httpx.Response]:
        request.headers["Authorization"] = f"Bearer {self._get_access_token()}"
        yield request


def _required_env(name: str) -> str:
    value = os.environ.get(name)
    if not value:
        pytest.skip(f"{name} is not set")
    return value


async def _assert_add_tool_works(
    mcp_server_url: str,
    tool_name: str,
    auth: httpx.Auth,
) -> None:
    async with create_mcp_http_client(auth=auth) as http_client:
        async with streamable_http_client(mcp_server_url, http_client=http_client) as (
            read_stream,
            write_stream,
            _get_session_id,
        ):
            async with ClientSession(
                read_stream,
                write_stream,
                client_info=Implementation(
                    name="agentcore-gw-repro-test-client",
                    version="0.1.0",
                ),
            ) as session:
                await session.initialize()

                tools_result = await session.list_tools()
                tools = tools_result.tools
                tool_names = [tool.name for tool in tools]
                print(f"Connected to {mcp_server_url}, found {len(tools)} tools: {tool_names}")

                assert tool_name in tool_names

                result = await session.call_tool(tool_name, {"a": 2, "b": 3})
                print(result)

                assert result.isError is False


async def test_runtime_mcp_lists_tools_and_answers_tool_call() -> None:
    await _assert_add_tool_works(_required_env("RUNTIME_URL"), "add", CognitoClientCredentialsHTTPXAuth())


async def test_stateless_runtime_mcp_lists_tools_and_answers_tool_call() -> None:
    await _assert_add_tool_works(
        _required_env("STATELESS_RUNTIME_URL"), "add", CognitoClientCredentialsHTTPXAuth()
    )


async def test_dynamic_tools_resolution_with_stateful_target_sessions_fails_authorization() -> None:
    with pytest.raises(Exception):
        await _assert_add_tool_works(_required_env("DYNAMIC_GATEWAY_URL"), "calc___add", SigV4HTTPXAuthz())


async def test_dynamic_tools_resolution_without_mcp_sessions_lists_tools_and_answers_tool_call() -> None:
    await _assert_add_tool_works(_required_env("STATELESS_GATEWAY_URL"), "calc___add", SigV4HTTPXAuthz())
