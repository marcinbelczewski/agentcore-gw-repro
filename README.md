# AgentCore Gateway dynamic MCP target interceptor/JWT repro

This repository is a small reproducible case for an AgentCore Gateway dynamic MCP target issue where target authorization is supplied by a Gateway REQUEST interceptor.

It deploys:

- one stateful FastMCP server to AgentCore Runtime (`STATELESS_HTTP=false`)
- one stateless FastMCP server to AgentCore Runtime (`STATELESS_HTTP=true`)
- one dynamic AgentCore Gateway that uses MCP sessions and targets the stateful runtime
- one dynamic AgentCore Gateway with Gateway MCP `session_configuration` omitted and targets the stateless runtime
- one Cognito user pool/client for client-credentials JWTs
- one Gateway REQUEST interceptor Lambda that mints a Cognito access token and injects it as `Authorization: Bearer <token>`

Both AgentCore Runtime targets are protected by a custom JWT authorizer. The Gateway targets intentionally have no static credential provider configuration; target authorization is expected to come from the interceptor-generated `Authorization` header.

This models systems where outbound target authorization must be dynamic and cannot be represented by a static Gateway credential provider.

## Current finding

Direct calls to both AgentCore Runtime endpoints with a Cognito client-credentials JWT work.

The Gateway with MCP sessions enabled fails during dynamic `tools/list` target initialization with:

```text
MCP initialization failed: Authorization error when sending message
```

The Gateway with MCP `session_configuration` omitted and a stateless MCP target works: it lists `calc___add` and successfully calls it.

This demonstrates that the REQUEST interceptor can mint and inject target authorization headers for normal stateless target calls, but the Gateway's internal stateful MCP target-session initialization does not use the interceptor-injected target authorization header.

A related observation: a `DEFAULT` listing target is not useful for this repro. When target auth depends on a request interceptor, create/update-time default tool discovery happens outside a client request/interceptor context and fails authorization immediately. This repro therefore uses dynamic targets only.

## Repository layout

- `main.py` contains a minimal FastMCP server with one `add(a, b)` tool. It uses `STATELESS_HTTP` to choose FastMCP `stateless_http` mode and logs inbound requests/outbound responses.
- `interceptor/request_logger.py` contains the Gateway REQUEST interceptor Lambda. It logs each interceptor event with sensitive headers redacted, obtains a Cognito client-credentials access token, and injects `Authorization: Bearer <token>` into the transformed MCP request headers.
- `infra/` contains Terraform for both AgentCore Runtimes, both Gateways, dynamic targets, Cognito resources, interceptor Lambda, IAM roles, and generated `.env` values.
- `test_deployed.py` contains deployed tests that encode the expected behavior.

## Deploy

This project uses a zip based AgentCore Runtime package. The Makefile builds `dist/`, uploads it through Terraform, creates the runtime/gateway/interceptor infrastructure, and writes `.env` in the repository root.

```bash
make deploy
```

The generated `.env` includes runtime/gateway URLs and Cognito client-credentials values:

```text
RUNTIME_URL=...
STATELESS_RUNTIME_URL=...
DYNAMIC_GATEWAY_URL=...
DYNAMIC_GATEWAY_ID=...
DYNAMIC_GATEWAY_TARGET_ID=...
STATELESS_GATEWAY_URL=...
STATELESS_GATEWAY_ID=...
STATELESS_GATEWAY_TARGET_ID=...
COGNITO_TOKEN_URL=...
COGNITO_CLIENT_ID=...
COGNITO_CLIENT_SECRET=...
COGNITO_SCOPE=...
```

The pytest configuration loads `.env` automatically via `pytest-dotenv`. The file contains `COGNITO_CLIENT_SECRET` and is intentionally ignored by git.

## Run the repro

```bash
uv run pytest -q -s test_deployed.py
```

Expected behavior:

- `test_runtime_mcp_lists_tools_and_answers_tool_call` passes.
- `test_stateless_runtime_mcp_lists_tools_and_answers_tool_call` passes.
- `test_dynamic_tools_resolution_with_stateful_target_sessions_fails_authorization` passes by asserting that the stateful Gateway path fails authorization during target initialization.
- `test_dynamic_tools_resolution_without_mcp_sessions_lists_tools_and_answers_tool_call` passes.

The expected overall pytest result is therefore:

```text
4 passed
```

## Intended target-auth flow

```text
client -> gateway: initialize/tools/list/tools/call, signed with AWS IAM/SigV4
Gateway REQUEST interceptor runs
interceptor -> Cognito: client_credentials token request
interceptor -> gateway: transformed MCP request with Authorization: Bearer <Cognito access token>
gateway -> runtime target: target MCP request using interceptor-injected Bearer token
runtime target -> gateway: MCP response
```

Observed behavior:

- This works when Gateway MCP `session_configuration` is omitted and the target MCP server is stateless.
- This fails when Gateway MCP sessions are enabled and the target MCP server is stateful, because the internal target-session initialization path fails JWT authorization.

## Useful log commands

Get runtime log group names from Terraform state:

```bash
terraform -chdir=infra state show aws_bedrockagentcore_agent_runtime.mcp | grep agent_runtime_id
terraform -chdir=infra state show aws_bedrockagentcore_agent_runtime.mcp_stateless | grep agent_runtime_id
```

Tail the stateful runtime logs:

```bash
RUNTIME_ID=$(jq -r '.resources[] | select(.type=="aws_bedrockagentcore_agent_runtime" and .name=="mcp") | .instances[0].attributes.agent_runtime_id' infra/terraform.tfstate)
aws logs tail "/aws/bedrock-agentcore/runtimes/${RUNTIME_ID}-DEFAULT" --follow
```

Tail the stateless runtime logs:

```bash
STATELESS_RUNTIME_ID=$(jq -r '.resources[] | select(.type=="aws_bedrockagentcore_agent_runtime" and .name=="mcp_stateless") | .instances[0].attributes.agent_runtime_id' infra/terraform.tfstate)
aws logs tail "/aws/bedrock-agentcore/runtimes/${STATELESS_RUNTIME_ID}-DEFAULT" --follow
```

Gateway vended logs are configured under `/aws/vendedlogs/bedrock-agentcore/gateway/<gateway-id>`:

```bash
source .env
aws logs tail "/aws/vendedlogs/bedrock-agentcore/gateway/${DYNAMIC_GATEWAY_ID}" --follow
aws logs tail "/aws/vendedlogs/bedrock-agentcore/gateway/${STATELESS_GATEWAY_ID}" --follow
```

The request interceptor Lambda writes to `/aws/lambda/agentcore-gw-repro-request-interceptor`:

```bash
aws logs tail /aws/lambda/agentcore-gw-repro-request-interceptor --follow
```

With `pass_request_headers = true`, the interceptor logs client-to-gateway MCP messages and redacts sensitive headers such as `Authorization`, cookies, and AWS security tokens before writing to stdout.

## Cleanup

```bash
make destroy
```
