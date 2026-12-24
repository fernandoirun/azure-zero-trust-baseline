# Who gets in, with what, and for how long. Six policies, one resource: whatever has to be true
# of all of them, such as the emergency exclusion, is written once.

locals {
  strength = {
    mfa                = "/policies/authenticationStrengthPolicies/00000000-0000-0000-0000-000000000002"
    phishing_resistant = "/policies/authenticationStrengthPolicies/00000000-0000-0000-0000-000000000004"
  }

  everyone = { users = ["All"], groups = [], roles = [] }

  # Microsoft's list of roles that deserve more. Role template IDs are the same in every tenant.
  privileged_roles = {
    "Application Administrator"               = "9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3"
    "Authentication Administrator"            = "c4e39bd9-1100-46d3-8c65-fb160da0071f"
    "Billing Administrator"                   = "b0f54661-2d74-4c50-afa3-1ec803f12efe"
    "Cloud Application Administrator"         = "158c047a-c907-4556-b7ef-446551a6b5f7"
    "Conditional Access Administrator"        = "b1be1c3e-b65d-4f19-8427-f6fa0d97feb9"
    "Exchange Administrator"                  = "29232cdf-9323-42fd-ade2-1d097af3e4de"
    "Global Administrator"                    = "62e90394-69f5-4237-9190-012177145e10"
    "Helpdesk Administrator"                  = "729827e3-9c14-49f7-bb1b-9608f156bbb8"
    "Password Administrator"                  = "966707d0-3269-4727-9be2-8c3a10f19b9d"
    "Privileged Authentication Administrator" = "7be44c8a-adaf-4e2a-84d6-ab2649e08a13"
    "Privileged Role Administrator"           = "e8611ab8-c189-46e8-94e1-60213ab1f814"
    "Security Administrator"                  = "194ae4cb-b126-40b2-bd5b-6091b380977d"
    "SharePoint Administrator"                = "f28a1f50-f6e7-4571-818b-6a12f2af6b6c"
    "User Administrator"                      = "fe930be7-5e62-47db-91af-98c3a49a38b1"
  }

  policies = {
    CA01 = {
      name     = "Block sign-in methods that cannot ask for MFA"
      who      = local.everyone
      clients  = ["exchangeActiveSync", "other"]
      what     = { apps = ["All"] }
      strength = null # blocks
    }
    CA02 = {
      name     = "MFA for everybody, everywhere"
      who      = local.everyone
      what     = { apps = ["All"] } # no exceptions: an excluded application is a door
      strength = local.strength.mfa
    }
    CA03 = {
      name = "Administrators: MFA that cannot be phished, and again every 4 hours"
      # The group as well as the roles: PIM has not given them the role yet when they sign in to ask for it.
      who      = { users = [], groups = [var.foundation.admin_accounts_group_id], roles = values(local.privileged_roles) }
      what     = { apps = ["All"] }
      strength = local.strength.phishing_resistant
      hours    = 4
    }
    CA04 = {
      name     = "Managing Azure: MFA that cannot be phished, whoever you are"
      who      = local.everyone
      what     = { apps = ["797f4846-ba00-4fd7-ba43-dac1f8f63013"] } # Azure Resource Manager
      strength = local.strength.phishing_resistant
    }
    CA05 = {
      name     = "Block device codes and sign-in transfer"
      who      = local.everyone
      flows    = ["authenticationTransfer", "deviceCodeFlow"]
      what     = { apps = ["All"] }
      strength = null # blocks
    }
    CA06 = {
      name     = "Registering a new MFA method needs MFA"
      who      = local.everyone
      what     = { actions = ["urn:user:registersecurityinfo"] }
      strength = local.strength.mfa
      # Guests register in their own company.
      no_guests = true
    }
  }

  state = {
    off         = "disabled"
    report_only = "enabledForReportingButNotEnforced"
    pilot       = "enabled"
    everyone    = "enabled"
  }
  pilot = { users = [], groups = [var.pilot_group_id], roles = [] }
}

data "azuread_group" "emergency" {
  object_id        = var.emergency_group_id
  security_enabled = true
}

data "azuread_user" "emergency" {
  for_each  = toset(data.azuread_group.emergency.members)
  object_id = each.key
}

locals {
  emergency = data.azuread_group.emergency
  emergency_accounts_ready = alltrue([
    for u in data.azuread_user.emergency :
    u.account_enabled && !u.onpremises_sync_enabled && endswith(u.user_principal_name, ".onmicrosoft.com")
  ])
}

resource "azuread_conditional_access_policy" "this" {
  for_each = local.policies

  display_name = "${each.key} - ${each.value.name}"
  state        = local.state[var.rollout[each.key]]

  conditions {
    client_app_types                     = try(each.value.clients, ["all"])
    authentication_flow_transfer_methods = try(each.value.flows, null)

    applications {
      included_applications = try(each.value.what.apps, null)
      included_user_actions = try(each.value.what.actions, null)
    }

    users {
      included_users  = (var.rollout[each.key] == "pilot" ? local.pilot : each.value.who).users
      included_groups = (var.rollout[each.key] == "pilot" ? local.pilot : each.value.who).groups
      included_roles  = (var.rollout[each.key] == "pilot" ? local.pilot : each.value.who).roles
      excluded_groups = [local.emergency.object_id] # out of every policy; CA06 also leaves guests out, below

      dynamic "excluded_guests_or_external_users" {
        for_each = try(each.value.no_guests, false) ? [1] : []
        content {
          guest_or_external_user_types = ["b2bCollaborationGuest", "b2bCollaborationMember", "b2bDirectConnectUser", "internalGuest", "otherExternalUser", "serviceProvider"]
          external_tenants {
            membership_kind = "all"
          }
        }
      }
    }
  }

  grant_controls {
    operator                          = "OR"
    built_in_controls                 = each.value.strength == null ? ["block"] : null
    authentication_strength_policy_id = each.value.strength
  }

  dynamic "session_controls" {
    for_each = try([each.value.hours], [])
    content {
      sign_in_frequency        = session_controls.value
      sign_in_frequency_period = "hours"
      persistent_browser_mode  = "never"
    }
  }

  # Nobody turns on a lock without checking that the spare key works.
  # Turning a policy off is always allowed: that is what you need on the bad day.
  lifecycle {
    precondition {
      condition     = var.rollout[each.key] == "off" || length(local.emergency.members) >= 2
      error_message = "The emergency group needs at least two accounts."
    }
    precondition {
      condition     = var.rollout[each.key] == "off" || local.emergency.assignable_to_role
      error_message = "The emergency group has to be role-assignable. Otherwise a Groups Administrator could add an account and skip every policy."
    }
    precondition {
      condition     = var.rollout[each.key] == "off" || (length(local.emergency.dynamic_membership) == 0 && !local.emergency.onpremises_sync_enabled)
      error_message = "The emergency group has to be cloud-only, with members added by hand."
    }
    precondition {
      condition     = var.rollout[each.key] == "off" || local.emergency_accounts_ready
      error_message = "Every emergency account has to be enabled, cloud-only and on the *.onmicrosoft.com domain."
    }
  }
}
