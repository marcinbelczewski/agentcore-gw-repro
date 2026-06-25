# AgentCore Gateway dynamic MCP target session repro

This repository is a small reproducible case for an AgentCore Gateway dynamic MCP target issue. It deploys one MCP server to AgentCore Runtime and exposes it through two AgentCore Gateways that point at the same runtime target:

- `agentcore-gw-repro-default`, target `listing_mode = "DEFAULT"`
- `agentcore-gw-repro-dynamic`, target `listing_mode = "DYNAMIC"`

The default gateway works because tool metadata is collected and cached when the target is created. The dynamic gateway should discover tools at request time, which is required for real systems where tool visibility depends on caller entitlements. For example, two users may connect to the same gateway and see different tool lists because one user is allowed to call fewer downstream tools.

The repro shows that dynamic tool discovery initializes the runtime target with an invalid `mcp-session-id`. The value sent as the MCP session ID is actually the AgentCore Gateway target ID, not a session ID previously issued by the MCP server. The target correctly returns `404` for the unknown session, and the gateway does not retry initialization without the bad session header.

MCP sessions matter for AgentCore Runtime targets even when the tool implementation itself is stateless. A stable target session lets AgentCore keep the runtime instance warm between target calls, reducing cold starts and latency.

## Repository layout

- `main.py` contains a minimal FastMCP server with one `add(a, b)` tool. It also installs diagnostic ASGI middleware that logs inbound requests and outbound responses.
- `infra/` contains Terraform for the AgentCore Runtime, both gateways, both targets, IAM roles, and generated `.env` values.
- `test_deployed.py` contains three deployed tests:
  - direct runtime MCP call
  - default gateway MCP call
  - dynamic gateway MCP call

## Deploy

This project uses a zip based AgentCore Runtime package. The Makefile builds `dist/`, uploads it through Terraform, creates both gateways, and writes `.env` in the repository root.

```bash
make deploy
```

The generated `.env` includes:

```text
RUNTIME_URL=...
DEFAULT_GATEWAY_URL=...
DEFAULT_GATEWAY_TARGET_ID=...
DYNAMIC_GATEWAY_URL=...
DYNAMIC_GATEWAY_TARGET_ID=...
```

The pytest configuration loads `.env` automatically via `pytest-dotenv`.

## Reproduce the issue

To reproduce the original failure, disable the runtime-side mitigation in `infra/runtime.tf`:

```hcl
environment_variables = {
  "STRIP_MCP_SESSION_ID_ON_INITIALIZE" = "no"
}
```

Deploy and run the three tests:

```bash
make deploy
uv run pytest -q -s test_deployed.py
```

Expected behavior with mitigation disabled:

- `test_runtime_mcp_lists_tools_and_answers_tool_call` passes.
- `test_default_tools_resolution_mcp_lists_tools_and_answers_tool_call` passes.
- `test_dynamic_tools_resolution_mcp_lists_tools_and_answers_tool_call` fails during `tools/list`.

The default gateway is the control case. It lists `calc___add` and successfully calls it. The dynamic gateway is expected to do the same, but fails while it tries to discover tools dynamically.

## Log fragment that shows the anomaly

The runtime target receives an MCP `initialize` request from the dynamic gateway with `mcp-session-id` set to the dynamic gateway target ID. In this deployment the dynamic target ID is `LGQF0M6RZV`:

```json
{
  "type": "incoming_http_request",
  "method": "POST",
  "path": "/mcp",
  "headers": [
    ["accept", "application/json, text/event-stream"],
    ["mcp-protocol-version", "2025-11-25"],
    ["mcp-session-id", "LGQF0M6RZV"]
  ],
  "body": "{\"jsonrpc\":\"2.0\",\"method\":\"initialize\",\"id\":\"be655716-0\",\"params\":{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"clientInfo\":{\"name\":\"genesis-gateway\",\"version\":\"1.0.0\"}}}"
}
```

The target responds with `404` because that session never existed:

```json
{
  "type": "outgoing_http_response_start",
  "status": 404,
  "headers": [
    ["content-length", "91"],
    ["content-type", "application/json"]
  ]
}
```

This is different from a valid FastMCP session ID returned by the runtime target, which looks like a 32 character hex value:

```text
b7a4899d40484eebb6bd287bdc7bda78
```

In the failing dynamic case, no follow-up `initialize` without `mcp-session-id` reaches the runtime target.

## Compare with the default gateway

The default gateway path succeeds. Runtime logs show that the target is initialized and then the gateway uses the returned runtime MCP session ID for subsequent calls. The client `tools/list` request is answered by the gateway from cached target metadata, so no dynamic target `tools/list` is needed.

A simplified successful default flow is:

```text
client -> default gateway: initialize
client -> default gateway: tools/list
client -> default gateway: tools/call calc___add

default gateway -> runtime target: initialize without mcp-session-id
runtime target -> default gateway: 200, mcp-session-id=<valid runtime session>
default gateway -> runtime target: tools/call add with mcp-session-id=<valid runtime session>
```

The dynamic flow fails before it can list target tools:

```text
client -> dynamic gateway: initialize
client -> dynamic gateway: tools/list

dynamic gateway -> runtime target: initialize with mcp-session-id=<gateway target id>
runtime target -> dynamic gateway: 404 unknown session
```

## Runtime-side mitigation in this repo

`main.py` includes a diagnostic middleware mitigation controlled by `STRIP_MCP_SESSION_ID_ON_INITIALIZE`. The current Terraform configuration enables it:

```hcl
environment_variables = {
  "STRIP_MCP_SESSION_ID_ON_INITIALIZE" = "yes"
}
```

When enabled, the middleware inspects MCP `initialize` requests before FastMCP sees them. It removes `mcp-session-id` only when the value does not look like a real runtime MCP session ID. It preserves values that look like FastMCP session IDs, including 32 character hex strings and canonical UUIDs.

This preserves a valid second `initialize` that carries an existing runtime session ID, but strips the anomalous AgentCore target ID value such as `LGQF0M6RZV`.

With the mitigation enabled, redeploy and rerun:

```bash
make deploy
uv run pytest -q -s test_deployed.py
```

Expected behavior with mitigation enabled: all three tests pass.

The mitigation is intentionally local to this repro. It is not a general MCP recommendation, because MCP session IDs are opaque by specification. It works here because the invalid value is the AgentCore target ID shape, while the runtime MCP server emits session IDs with a different shape.

## Additional behavior after mitigation

With the mitigation enabled, the dynamic gateway test passes, but the runtime logs still show unexpected extra initialization traffic. For one recent successful dynamic test, the sequence beginning with `x-amzn-requestid = 7ff6865f-328b-469e-b610-81760eaab377` is:

```text
genesis-gateway -> runtime target: initialize with mcp-session-id=LGQF0M6RZV
runtime middleware: strips LGQF0M6RZV
runtime target -> genesis-gateway: 200, mcp-session-id=04b7ef2999a242058cc5186d21adf734

genesis-gateway -> runtime target: notifications/initialized with mcp-session-id=04b7ef2999a242058cc5186d21adf734

genesis-gateway -> runtime target: initialize again with mcp-session-id=04b7ef2999a242058cc5186d21adf734
runtime middleware: preserves 04b7ef2999a242058cc5186d21adf734
runtime target -> genesis-gateway: 200, same mcp-session-id

localhost managed-runtime-bundle -> runtime target: initialize with protocolVersion=2024-11-05
runtime target -> managed-runtime-bundle: 200, separate mcp-session-id

genesis-gateway -> runtime target: tools/list with mcp-session-id=04b7ef2999a242058cc5186d21adf734
runtime target -> genesis-gateway: 200, tools=[add]

genesis-gateway -> runtime target: initialize again with mcp-session-id=04b7ef2999a242058cc5186d21adf734
runtime middleware: preserves 04b7ef2999a242058cc5186d21adf734
genesis-gateway -> runtime target: notifications/initialized with mcp-session-id=04b7ef2999a242058cc5186d21adf734
genesis-gateway -> runtime target: tools/call add with mcp-session-id=04b7ef2999a242058cc5186d21adf734
```

The test client sends one `initialize` to the gateway, one `tools/list`, and one `tools/call`. The repeated target-side `initialize` requests have `clientInfo.name = "genesis-gateway"`, so they appear to be generated by AgentCore Gateway. The `managed-runtime-bundle` request is sent from localhost inside the runtime environment with `protocolVersion = "2024-11-05"`; it is not sent by this repository's test client.

This extra initialization traffic is not the primary failure, but it matters for latency. If the gateway re-initializes the target before each target operation, MCP sessions still keep the runtime warm, but every operation pays extra MCP initialization round trips.

## Useful log commands

Get the current runtime log group name from Terraform state:

```bash
RUNTIME_ID=$(jq -r '.resources[] | select(.type=="aws_bedrockagentcore_agent_runtime" and .name=="mcp") | .instances[0].attributes.agent_runtime_id' infra/terraform.tfstate)
aws logs tail "/aws/bedrock-agentcore/runtimes/${RUNTIME_ID}-DEFAULT" --follow
```

Gateway vended logs are configured under `/aws/vendedlogs/bedrock-agentcore/gateway/<gateway-id>`:

```bash
source .env
aws logs tail "/aws/vendedlogs/bedrock-agentcore/gateway/${DYNAMIC_GATEWAY_ID}" --follow
```

## Cleanup

```bash
make destroy
```

## Questions/issues for AWS Support

Please answer each numbered item explicitly.

1. For an MCP target with `listing_mode = "DYNAMIC"`, why does AgentCore Gateway initialize the runtime target with `mcp-session-id` set to the gateway target ID, for example `LGQF0M6RZV`? Is this expected behavior or a service bug?

2. If the runtime target returns `404` for an unknown MCP session, why does AgentCore Gateway not retry `initialize` without `mcp-session-id`? Is the lack of retry expected?

3. After the runtime-side mitigation strips the bad target-ID session value, dynamic listing works. However, the gateway still sends repeated `initialize` and `notifications/initialized` requests to the same runtime target session before normal operations such as `tools/list` and `tools/call`. Is that expected and MCP-compliant? If expected, why is this repeated initialization necessary?

4. What is the `managed-runtime-bundle` client that initializes the MCP server from `localhost` using `protocolVersion = "2024-11-05"` while the gateway uses `2025-11-25`? How often is this expected to happen, and is it documented?

5. Is `listing_mode = "DYNAMIC"` supported for AgentCore Gateway targets backed by AgentCore Runtime MCP servers when target sessions are stateful? This is important for entitlement-based systems where different callers must see different tool lists.

6. What is the recommended production-safe mitigation or configuration for this scenario? The runtime middleware in this repo is only a diagnostic workaround because MCP session IDs are opaque by specification.
