data "archive_file" "request_interceptor" {
  type        = "zip"
  source_file = "${path.module}/../interceptor/request_logger.py"
  output_path = abspath("${path.module}/.terraform/${local.name}-request-interceptor.zip")
}

resource "aws_cloudwatch_log_group" "request_interceptor" {
  name              = "/aws/lambda/${local.name}-request-interceptor"
  retention_in_days = 7
}

resource "aws_iam_role" "request_interceptor" {
  name               = "${local.name}-request-interceptor"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    sid     = "AssumeRolePolicy"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "request_interceptor" {
  statement {
    sid    = "WriteLogs"
    effect = "Allow"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = [
      "${aws_cloudwatch_log_group.request_interceptor.arn}:*",
    ]
  }
}

resource "aws_iam_role_policy" "request_interceptor" {
  role   = aws_iam_role.request_interceptor.id
  policy = data.aws_iam_policy_document.request_interceptor.json
}

resource "aws_lambda_function" "request_interceptor" {
  function_name    = "${local.name}-request-interceptor"
  role             = aws_iam_role.request_interceptor.arn
  handler          = "request_logger.handler"
  runtime          = "python3.13"
  filename         = data.archive_file.request_interceptor.output_path
  source_code_hash = data.archive_file.request_interceptor.output_base64sha256
  timeout          = 10

  environment {
    variables = {
      COGNITO_CLIENT_ID     = aws_cognito_user_pool_client.interceptor.id
      COGNITO_CLIENT_SECRET = aws_cognito_user_pool_client.interceptor.client_secret
      COGNITO_SCOPE         = local.cognito_scope
      COGNITO_TOKEN_URL     = "https://${aws_cognito_user_pool_domain.auth.domain}.auth.${data.aws_region.current.region}.amazoncognito.com/oauth2/token"
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.request_interceptor,
    aws_iam_role_policy.request_interceptor,
  ]
}
