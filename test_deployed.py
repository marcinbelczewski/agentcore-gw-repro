import os
import pytest
from mcp import ClientSession, Implementation
from mcp.client.streamable_http import create_mcp_http_client, streamable_http_client
from sigv4 import SigV4HTTPXAuthz



def _required_env(name: str) -> str:
    value = os.environ.get(name)
    if not value:
        pytest.skip(f"{name} is not set")
    return value

async def _assert_add_tool_works(mcp_server_url: str, tool_name: str) -> None:
    async with create_mcp_http_client(auth=SigV4HTTPXAuthz()) as http_client:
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
                    )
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
    await _assert_add_tool_works(_required_env("RUNTIME_URL"), "add")


async def test_default_tools_resolution_mcp_lists_tools_and_answers_tool_call() -> None:
    await _assert_add_tool_works(_required_env("DEFAULT_GATEWAY_URL"), "calc___add")


async def test_dynamic_tools_resolution_mcp_lists_tools_and_answers_tool_call() -> None:
    await _assert_add_tool_works(_required_env("DYNAMIC_GATEWAY_URL"), "calc___add")

