variable "delivery_types" {
  description = "Vended delivery types to create. APPLICATION_LOGS and USAGE_LOGS share one CloudWatch log group; TRACES creates trace delivery to X-Ray."
  type        = set(string)
  default     = ["APPLICATION_LOGS", "TRACES"]
  nullable    = false

  validation {
    condition = alltrue([
      for delivery_type in var.delivery_types : contains(["APPLICATION_LOGS", "USAGE_LOGS", "TRACES"], delivery_type)
    ])
    error_message = "delivery_types may contain only APPLICATION_LOGS, USAGE_LOGS, and TRACES."
  }
}

variable "resource_arn" {
  description = "ARN of the resource for which vended logs or traces should be delivered."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:[^:]+:[^:]+:[^:]*:[^:]*:[^/]+/.+$", var.resource_arn))
    error_message = "resource_arn must be a valid ARN with a slash-separated resource type and name."
  }
}
