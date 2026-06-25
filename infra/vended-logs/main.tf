resource "aws_cloudwatch_log_group" "vended" {
  for_each = length(setintersection(var.delivery_types, [
    "APPLICATION_LOGS",
    "USAGE_LOGS",
  ])) > 0 ? { vended = true } : {}

  name = local.log_group_name

  retention_in_days = 7
}

resource "aws_cloudwatch_log_delivery_source" "vended" {
  for_each = var.delivery_types

  name         = "${local.resource_name}-${each.key}"
  resource_arn = var.resource_arn
  log_type     = each.key
}

resource "aws_cloudwatch_log_delivery_destination" "vended" {
  for_each = aws_cloudwatch_log_delivery_source.vended

  name = each.value.name

  delivery_destination_type = each.key == "TRACES" ? "XRAY" : "CWL"

  dynamic "delivery_destination_configuration" {
    for_each = each.key == "TRACES" ? {} : aws_cloudwatch_log_group.vended

    content {
      destination_resource_arn = delivery_destination_configuration.value.arn
    }
  }
}

resource "aws_cloudwatch_log_delivery" "vended" {
  for_each = aws_cloudwatch_log_delivery_source.vended

  delivery_source_name     = each.value.name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.vended[each.key].arn
}
