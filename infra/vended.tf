module "runtime" {
  source       = "./vended-logs"
  resource_arn = aws_bedrockagentcore_agent_runtime.mcp.agent_runtime_arn
}

module "default_gateway" {
  source       = "./vended-logs"
  resource_arn = aws_bedrockagentcore_gateway.default.gateway_arn
}

module "dynamic_gateway" {
  source       = "./vended-logs"
  resource_arn = aws_bedrockagentcore_gateway.dynamic.gateway_arn
}
