variable "subscription_id" {
  description = "Subscription that holds everything."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant."
  type        = string
}

variable "foundation" {
  description = "Output for_security of 1-foundation, copied as it is."
  type = object({
    workspace_id            = string
    admin_accounts_group_id = string
    privileged_group_ids    = list(string)
    pipelines               = map(object({ client_id = string, object_id = string }))
  })
}

variable "emergency_group_id" {
  description = "Group with the two emergency accounts. A person creates it by hand and Terraform only reads it: whoever controls Terraform must not control the last key."
  type        = string
}

variable "pilot_group_id" {
  description = "A handful of people, one of them not technical, who try each policy before everybody else."
  type        = string
}

variable "rollout" {
  description = "Phase of each Conditional Access policy: off, report_only, pilot or everyone."
  type        = map(string)
  default = {
    CA01 = "report_only"
    CA02 = "report_only"
    CA03 = "report_only"
    CA04 = "report_only"
    CA05 = "report_only"
    CA06 = "off"
  }

  validation {
    condition     = toset(keys(var.rollout)) == toset(keys(local.policies))
    error_message = "Give a phase to every policy, and only to policies that exist."
  }

  validation {
    condition     = alltrue([for phase in values(var.rollout) : contains(["off", "report_only", "pilot", "everyone"], phase)])
    error_message = "The phases are off, report_only, pilot and everyone."
  }

  # Entra ID does not evaluate policies about "user actions" in report-only mode: it would look tested and would not be.
  validation {
    condition     = lookup(var.rollout, "CA06", "off") != "report_only"
    error_message = "CA06 has no report-only mode. Go from off to pilot."
  }
}
