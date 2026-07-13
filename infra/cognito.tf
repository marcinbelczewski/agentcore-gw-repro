locals {
  cognito_resource_server_identifier = local.name
  cognito_scope_name                 = "invoke"
  cognito_scope                      = "${local.cognito_resource_server_identifier}/${local.cognito_scope_name}"
}

resource "aws_cognito_user_pool" "auth" {
  name = local.name
}

resource "aws_cognito_resource_server" "runtime" {
  identifier = local.cognito_resource_server_identifier
  name       = local.name

  scope {
    scope_name        = local.cognito_scope_name
    scope_description = "Invoke the AgentCore Runtime target"
  }

  user_pool_id = aws_cognito_user_pool.auth.id
}

resource "aws_cognito_user_pool_client" "interceptor" {
  name                                 = "${local.name}-interceptor"
  user_pool_id                         = aws_cognito_user_pool.auth.id
  generate_secret                      = true
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["client_credentials"]
  allowed_oauth_scopes                 = [local.cognito_scope]

  depends_on = [
    aws_cognito_resource_server.runtime,
  ]
}

resource "aws_cognito_user_pool_domain" "auth" {
  domain       = "${local.name}-${data.aws_caller_identity.current.account_id}"
  user_pool_id = aws_cognito_user_pool.auth.id
}
