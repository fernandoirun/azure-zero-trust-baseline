# Who can become an administrator, of what, and for how long.
# The role stays on an empty group. What is temporary is being in the group.

locals {
  tiers = {
    tier0 = {
      what        = "Identity and the whole subscription"
      max         = "PT1H"
      approval    = true # by another tier 0 administrator
      entra_roles = ["Global Administrator"]
      azure_roles = {
        "Owner"                         = local.subscription
        "Storage Blob Data Contributor" = azurerm_storage_account.state.id
      }
    }
    tier1 = {
      what        = "The portal and the alerts"
      max         = "PT4H"
      approval    = false
      entra_roles = []
      azure_roles = {
        "Contributor"                  = azurerm_resource_group.this["portal"].id
        "Microsoft Sentinel Responder" = azurerm_resource_group.this["security"].id
      }
    }
    tier2 = {
      what        = "People's passwords and tickets"
      max         = "PT8H"
      approval    = false
      entra_roles = ["Helpdesk Administrator"]
      azure_roles = {}
    }
  }

  # Role template IDs are the same in every tenant.
  entra_role_ids = {
    "Global Administrator"   = "62e90394-69f5-4237-9190-012177145e10"
    "Helpdesk Administrator" = "729827e3-9c14-49f7-bb1b-9608f156bbb8"
  }

  eligible    = merge([for tier in keys(local.tiers) : { for id in var.admins[tier] : "${tier}/${id}" => { tier = tier, id = id } }]...)
  entra_roles = merge([for tier, t in local.tiers : { for role in t.entra_roles : "${tier}/${role}" => { tier = tier, role = role } }]...)
  azure_roles = merge([for tier, t in local.tiers : { for role, scope in t.azure_roles : "${tier}/${role}" => { tier = tier, role = role, scope = scope } }]...)
}

resource "azuread_group_without_members" "tier" {
  for_each = local.tiers

  display_name       = "sg-${each.key}"
  description        = "${each.value.what}. Empty unless somebody has activated it."
  security_enabled   = true
  assignable_to_role = true # only tier 0 can change its members
  owners             = var.emergency_account_ids
}

# People who can approve a tier 0 activation. Fixed on purpose: an empty group approves nothing.
resource "azuread_group" "approvers" {
  display_name       = "sg-tier0-approvers"
  security_enabled   = true
  assignable_to_role = true
  owners             = var.emergency_account_ids
  members            = var.admins.tier0
}

# Grants nothing. Conditional Access uses it to ask these accounts for more than anybody else.
resource "azuread_group" "admin_accounts" {
  display_name       = "sg-admin-accounts"
  security_enabled   = true
  assignable_to_role = true
  owners             = var.emergency_account_ids
  members            = setunion(var.admins.tier0, var.admins.tier1, var.admins.tier2)
}

resource "azuread_group_role_management_policy" "tier" {
  for_each = local.tiers

  group_id = azuread_group_without_members.tier[each.key].object_id
  role_id  = "member"

  activation_rules {
    maximum_duration                   = each.value.max
    require_justification              = true
    require_multifactor_authentication = true
    require_approval                   = each.value.approval

    dynamic "approval_stage" {
      for_each = each.value.approval ? [1] : []
      content {
        primary_approver {
          type      = "groupMembers"
          object_id = azuread_group.approvers.object_id
        }
      }
    }
  }

  # Being eligible does not expire: people leave through a reviewed change to this repository.
  eligible_assignment_rules {
    expiration_required = false
  }

  # Being in the group without activating it always does.
  active_assignment_rules {
    expiration_required                = true
    expire_after                       = "P15D"
    require_justification              = true
    require_multifactor_authentication = true
  }

  notification_rules {
    eligible_activations {
      admin_notifications {
        notification_level    = "All"
        default_recipients    = true
        additional_recipients = [var.security_email]
      }
    }
  }

  lifecycle {
    postcondition {
      condition     = self.activation_rules[0].require_approval == each.value.approval && self.activation_rules[0].maximum_duration == each.value.max && !self.eligible_assignment_rules[0].expiration_required
      error_message = "Entra ID kept its own rules on a group it had just created (azuread#1517). Run terraform apply again."
    }
  }
}

resource "azuread_privileged_access_group_eligibility_schedule" "admin" {
  for_each = local.eligible

  group_id             = azuread_group_without_members.tier[each.value.tier].object_id
  principal_id         = each.value.id
  assignment_type      = "member"
  permanent_assignment = true
  justification        = "Listed in 1-foundation"

  depends_on = [azuread_group_role_management_policy.tier] # first the rules, then the people
}

resource "azuread_directory_role_assignment" "tier" {
  for_each = local.entra_roles

  role_id             = local.entra_role_ids[each.value.role]
  principal_object_id = azuread_group_without_members.tier[each.value.tier].object_id
}

resource "azurerm_role_assignment" "tier" {
  for_each = local.azure_roles

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azuread_group_without_members.tier[each.value.tier].object_id
  principal_type       = "Group"
}
