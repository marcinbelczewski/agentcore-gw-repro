from main import DumpHTTPRequestMiddleware


def test_valid_fastmcp_session_id_is_not_stripped() -> None:
    assert DumpHTTPRequestMiddleware._looks_like_valid_mcp_session_id(
        "b7a4899d40484eebb6bd287bdc7bda78"
    ) is True


def test_agentcore_target_id_session_id_is_stripped() -> None:
    assert DumpHTTPRequestMiddleware._looks_like_valid_mcp_session_id("LGQF0M6RZV") is False
