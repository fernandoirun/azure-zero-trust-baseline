variable "subscription_id" {
  description = "Subscription that holds everything."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant."
  type        = string
}

variable "foundation" {
  description = "Output for_portal of 1-foundation, copied as it is."
  type = object({
    workspace_id        = string
    resource_group_name = string
    location            = string
    portal = object({
      name               = string
      client_id          = string
      identity_id        = string
      identity_client_id = string
    })
  })
}

variable "allowed_hosts" {
  description = "Other companies' hosts the portal may call, one exact name each. The first one brings the firewall, and its bill."
  type        = set(string)
  default     = []

  validation {
    condition     = alltrue([for host in var.allowed_hosts : can(regex("^([a-z0-9-]+\\.)+[a-z]{2,}$", host))])
    error_message = "Write complete host names, in lower case and without wildcards: a wildcard is a hole in the list."
  }
}
