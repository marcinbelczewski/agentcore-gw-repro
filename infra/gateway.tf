resource "aws_iam_role" "gateway" {
  name               = "${local.name}-gateway"
  assume_role_policy = data.aws_iam_policy_document.agentcore_trust.json
}

data "aws_iam_policy_document" "gateway" {
  statement {
    sid    = "InvokeAgentCoreMcpTargets"
    effect = "Allow"

    actions = [
      "bedrock-agentcore:InvokeAgentRuntime",
    ]

    resources = [
      aws_bedrockagentcore_agent_runtime.mcp.agent_runtime_arn,
      "${aws_bedrockagentcore_agent_runtime.mcp.agent_runtime_arn}/*",
      aws_bedrockagentcore_agent_runtime.mcp_stateless.agent_runtime_arn,
      "${aws_bedrockagentcore_agent_runtime.mcp_stateless.agent_runtime_arn}/*",
    ]
  }

  statement {
    sid    = "InvokeRequestInterceptor"
    effect = "Allow"

    actions = [
      "lambda:InvokeFunction",
    ]

    resources = [
      aws_lambda_function.request_interceptor.arn,
    ]
  }
}

resource "aws_iam_role_policy" "targets" {
  name   = "mcp-targets"
  role   = aws_iam_role.gateway.id
  policy = data.aws_iam_policy_document.gateway.json
}

resource "time_sleep" "wait_for_gateway_mcp_target_permissions" {
  depends_on = [
    aws_iam_role_policy.targets,
    aws_bedrockagentcore_gateway.dynamic,
    aws_bedrockagentcore_gateway.stateless,
  ]
  create_duration = "30s"
}

resource "aws_bedrockagentcore_gateway" "dynamic" {
  name            = "${local.name}-dynamic"
  protocol_type   = "MCP"
  authorizer_type = "AWS_IAM"
  role_arn        = aws_iam_role.gateway.arn
  exception_level = "DEBUG"

  protocol_configuration {
    mcp {
      supported_versions = ["2025-11-25"]
      session_configuration {
        session_timeout_in_seconds = 900
      }
      streaming_configuration {
        enable_response_streaming = true
      }
    }
  }

  interceptor_configuration {
    interception_points = ["REQUEST"]

    input_configuration {
      pass_request_headers = true
    }

    interceptor {
      lambda {
        arn = aws_lambda_function.request_interceptor.arn
      }
    }
  }

  depends_on = [
    aws_iam_role_policy.targets,
  ]
}

resource "aws_bedrockagentcore_gateway_target" "dynamic" {
  gateway_identifier = aws_bedrockagentcore_gateway.dynamic.gateway_id
  name               = "calc"

  target_configuration {
    mcp {
      mcp_server {
        endpoint     = "https://bedrock-agentcore.${data.aws_region.current.region}.amazonaws.com/runtimes/${urlencode(aws_bedrockagentcore_agent_runtime.mcp.agent_runtime_arn)}/invocations"
        listing_mode = "DYNAMIC"
      }
    }
  }

  depends_on = [
    time_sleep.wait_for_gateway_mcp_target_permissions,
  ]
}

resource "aws_bedrockagentcore_gateway" "stateless" {
  name            = "${local.name}-stateless"
  protocol_type   = "MCP"
  authorizer_type = "AWS_IAM"
  role_arn        = aws_iam_role.gateway.arn
  exception_level = "DEBUG"

  protocol_configuration {
    mcp {
      supported_versions = ["2025-11-25"]
      streaming_configuration {
        enable_response_streaming = true
      }
    }
  }

  interceptor_configuration {
    interception_points = ["REQUEST"]

    input_configuration {
      pass_request_headers = true
    }

    interceptor {
      lambda {
        arn = aws_lambda_function.request_interceptor.arn
      }
    }
  }

  depends_on = [
    aws_iam_role_policy.targets,
  ]
}

resource "aws_bedrockagentcore_gateway_target" "stateless" {
  gateway_identifier = aws_bedrockagentcore_gateway.stateless.gateway_id
  name               = "calc"

  target_configuration {
    mcp {
      mcp_server {
        endpoint     = "https://bedrock-agentcore.${data.aws_region.current.region}.amazonaws.com/runtimes/${urlencode(aws_bedrockagentcore_agent_runtime.mcp_stateless.agent_runtime_arn)}/invocations"
        listing_mode = "DYNAMIC"
      }
    }
  }

  depends_on = [
    time_sleep.wait_for_gateway_mcp_target_permissions,
  ]
}
