locals {
  parsed_arn     = provider::aws::arn_parse(var.resource_arn)
  resource_parts = split("/", local.parsed_arn.resource)
  resource_type  = local.resource_parts[0]
  resource_name  = local.resource_parts[1]
  log_group_name = "/aws/vendedlogs/${local.parsed_arn.service}/${local.resource_type}/${local.resource_name}"
}
