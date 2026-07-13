data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "code" {
  bucket = local.name
}

data "aws_iam_policy_document" "agentcore_trust" {
  statement {
    sid     = "AssumeRolePolicy"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["bedrock-agentcore.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values = [
        "arn:aws:bedrock-agentcore:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"
      ]
    }
  }
}

resource "local_file" "env" {
  content = <<-EOT
AWS_REGION=${data.aws_region.current.region}
RUNTIME_URL=https://bedrock-agentcore.${data.aws_region.current.region}.amazonaws.com/runtimes/${urlencode(aws_bedrockagentcore_agent_runtime.mcp.agent_runtime_arn)}/invocations
STATELESS_RUNTIME_URL=https://bedrock-agentcore.${data.aws_region.current.region}.amazonaws.com/runtimes/${urlencode(aws_bedrockagentcore_agent_runtime.mcp_stateless.agent_runtime_arn)}/invocations
DYNAMIC_GATEWAY_URL=${aws_bedrockagentcore_gateway.dynamic.gateway_url}
DYNAMIC_GATEWAY_ID=${aws_bedrockagentcore_gateway.dynamic.gateway_id}
DYNAMIC_GATEWAY_TARGET_ID=${aws_bedrockagentcore_gateway_target.dynamic.target_id}
STATELESS_GATEWAY_URL=${aws_bedrockagentcore_gateway.stateless.gateway_url}
STATELESS_GATEWAY_ID=${aws_bedrockagentcore_gateway.stateless.gateway_id}
STATELESS_GATEWAY_TARGET_ID=${aws_bedrockagentcore_gateway_target.stateless.target_id}
COGNITO_TOKEN_URL=https://${aws_cognito_user_pool_domain.auth.domain}.auth.${data.aws_region.current.region}.amazoncognito.com/oauth2/token
COGNITO_CLIENT_ID=${aws_cognito_user_pool_client.interceptor.id}
COGNITO_CLIENT_SECRET=${aws_cognito_user_pool_client.interceptor.client_secret}
COGNITO_SCOPE=${local.cognito_scope}
EOT

  filename = "${path.module}/../.env"
}