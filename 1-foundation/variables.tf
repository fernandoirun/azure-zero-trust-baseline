variable "subscription_id" {
  description = "Subscription that holds everything."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant."
  type        = string
}

variable "setup_app" {
  description = "Temporary application that writes to Entra ID while this layer is applied. docs/rollout.md says how to create it, and when to delete it."
  type = object({
    client_id        = string
    certificate_path = string # .pfx
  })
}

variable "emergency_account_ids" {
  description = "Object IDs of the emergency accounts. They own the administrator groups: if nobody is written, the owner is whoever runs Terraform, for good."
  type        = set(string)

  validation {
    condition     = length(var.emergency_account_ids) >= 2
    error_message = "Two emergency accounts, kept in two places."
  }
}

variable "location" {
  description = "Azure region."
  type        = string
  default     = "francecentral" # Spain Central has no Sentinel, and West Europe takes no new customers
}

variable "company" {
  description = "Short name used in every resource name."
  type        = string
  default     = "lumen"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{2,9}$", var.company))
    error_message = "Use 3 to 10 lower-case letters or digits, starting with a letter."
  }
}

variable "admins" {
  description = "Object IDs of the administrators' separate admin accounts, by tier. Never their everyday accounts."
  type = object({
    tier0 = set(string)
    tier1 = set(string)
    tier2 = set(string)
  })

  validation {
    condition     = length(var.admins.tier0) >= 2
    error_message = "Tier 0 needs two people: nobody can approve their own request."
  }

  validation {
    condition     = length(setunion(var.admins.tier0, var.admins.tier1, var.admins.tier2)) == length(var.admins.tier0) + length(var.admins.tier1) + length(var.admins.tier2)
    error_message = "One account, one tier. Somebody who works in two tiers needs two accounts."
  }
}

variable "portal_users_group_id" {
  description = "Object ID of the group allowed to open the portal."
  type        = string
}

variable "github" {
  description = "Repository allowed to deploy. The numeric IDs are part of the token GitHub signs, so a renamed or recreated repository does not match."
  type = object({
    owner    = string
    owner_id = number
    repo     = string
    repo_id  = number
  })
}

variable "security_email" {
  description = "Mailbox that receives every alert, the role activations and the budget."
  type        = string
}

variable "monthly_budget" {
  description = "Euros a month. It warns, it does not cut anything off."
  type        = number
  default     = 60
}

variable "enforced_guardrails" {
  description = "Guardrails already moved from 'only report' to 'block'. Empty means nothing is blocked yet."
  type        = set(string)
  default     = []

  validation {
    condition     = length(setsubtract(var.enforced_guardrails, [for name, g in local.guardrails : name if try(g.parameters.effect, "Deny") == "Deny"])) == 0
    error_message = "One of these names is not a guardrail, or is one that can only report."
  }
}
