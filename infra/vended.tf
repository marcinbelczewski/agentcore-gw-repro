module "runtime" {
  source       = "./vended-logs"
  resource_arn = aws_bedrockagentcore_agent_runtime.mcp.agent_runtime_arn
}

module "runtime_stateless" {
  source       = "./vended-logs"
  resource_arn = aws_bedrockagentcore_agent_runtime.mcp_stateless.agent_runtime_arn
}

module "dynamic_gateway" {
  source       = "./vended-logs"
  resource_arn = aws_bedrockagentcore_gateway.dynamic.gateway_arn
}

module "stateless_gateway" {
  source       = "./vended-logs"
  resource_arn = aws_bedrockagentcore_gateway.stateless.gateway_arn
}
