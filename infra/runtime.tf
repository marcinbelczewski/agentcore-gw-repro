data "archive_file" "package" {
  type        = "zip"
  source_dir  = local.package_source_dir
  output_path = local.package_zip_path
}

resource "aws_s3_object" "package" {
  bucket       = aws_s3_bucket.code.bucket
  key          = "${local.name}-${data.archive_file.package.output_sha}.zip"
  source       = data.archive_file.package.output_path
  content_type = "application/zip"
  source_hash  = data.archive_file.package.output_base64sha256
}


resource "aws_iam_role" "runtime" {
  name               = "${local.name}-runtime"
  assume_role_policy = data.aws_iam_policy_document.agentcore_trust.json
}


data "aws_iam_policy_document" "runtime" {
  statement {
    sid    = "LogsCreateAndDescribe"
    effect = "Allow"
    actions = [
      "logs:DescribeLogStreams",
      "logs:CreateLogGroup",
    ]
    resources = [
      "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/bedrock-agentcore/runtimes/*"
    ]
  }

  statement {
    sid    = "LogsDescribeGroups"
    effect = "Allow"
    actions = [
      "logs:DescribeLogGroups",
    ]
    resources = [
      "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:*"
    ]
  }

  statement {
    sid    = "LogsWrite"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = [
      "arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:log-group:/aws/bedrock-agentcore/runtimes/*:log-stream:*"
    ]
  }

  statement {
    sid    = "Tracing"
    effect = "Allow"
    actions = [
      "xray:PutTraceSegments",
      "xray:PutTelemetryRecords",
      "xray:GetSamplingRules",
      "xray:GetSamplingTargets",
    ]
    resources = ["*"]
  }

  statement {
    sid    = "Metrics"
    effect = "Allow"
    actions = [
      "cloudwatch:PutMetricData",
    ]
    resources = ["*"]

    condition {
      test     = "StringEqualsIfExists"
      variable = "cloudwatch:namespace"
      values   = ["bedrock-agentcore"]
    }
  }

  statement {
    sid    = "CodePackageAccess"
    effect = "Allow"

    actions = [
      "s3:GetObject"
    ]

    resources = [
      "${aws_s3_bucket.code.arn}/*"
    ]
  }

  statement {
    sid    = "WorkloadIdentityAccess"
    effect = "Allow"

    actions = [
      "bedrock-agentcore:CreateWorkloadIdentity",
      "bedrock-agentcore:GetWorkloadAccessToken",
      "bedrock-agentcore:GetWorkloadAccessTokenForJWT",
      "bedrock-agentcore:GetWorkloadAccessTokenForUserId",
    ]

    resources = [
      "arn:aws:bedrock-agentcore:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:workload-identity-directory/default",
      "arn:aws:bedrock-agentcore:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:workload-identity-directory/default/workload-identity/*"
    ]
  }
}

resource "aws_iam_role_policy" "runtime" {
  role   = aws_iam_role.runtime.name
  policy = data.aws_iam_policy_document.runtime.json
}

resource "aws_bedrockagentcore_agent_runtime" "mcp" {
  agent_runtime_name = local.name_normalized
  role_arn           = aws_iam_role.runtime.arn

  authorizer_configuration {
    custom_jwt_authorizer {
      discovery_url   = "https://cognito-idp.${data.aws_region.current.region}.amazonaws.com/${aws_cognito_user_pool.auth.id}/.well-known/openid-configuration"
      allowed_clients = [aws_cognito_user_pool_client.interceptor.id]
      allowed_scopes  = [local.cognito_scope]
    }
  }

  agent_runtime_artifact {
    code_configuration {
      runtime     = "PYTHON_3_14"
      entry_point = ["main.py"]
      code {
        s3 {
          bucket = aws_s3_bucket.code.bucket
          prefix = aws_s3_object.package.key
        }
      }
    }
  }
  network_configuration {
    network_mode = "PUBLIC"
  }

  protocol_configuration {
    server_protocol = "MCP"
  }

  lifecycle_configuration {
    max_lifetime                 = 60
    idle_runtime_session_timeout = 60
  }

  environment_variables = {
    STATELESS_HTTP = "false"
  }
}

resource "aws_bedrockagentcore_agent_runtime" "mcp_stateless" {
  agent_runtime_name = "${local.name_normalized}_stateless"
  role_arn           = aws_iam_role.runtime.arn

  authorizer_configuration {
    custom_jwt_authorizer {
      discovery_url   = "https://cognito-idp.${data.aws_region.current.region}.amazonaws.com/${aws_cognito_user_pool.auth.id}/.well-known/openid-configuration"
      allowed_clients = [aws_cognito_user_pool_client.interceptor.id]
      allowed_scopes  = [local.cognito_scope]
    }
  }

  agent_runtime_artifact {
    code_configuration {
      runtime     = "PYTHON_3_14"
      entry_point = ["main.py"]
      code {
        s3 {
          bucket = aws_s3_bucket.code.bucket
          prefix = aws_s3_object.package.key
        }
      }
    }
  }
  network_configuration {
    network_mode = "PUBLIC"
  }

  protocol_configuration {
    server_protocol = "MCP"
  }

  lifecycle_configuration {
    max_lifetime                 = 60
    idle_runtime_session_timeout = 60
  }

  environment_variables = {
    STATELESS_HTTP = "true"
  }
}
