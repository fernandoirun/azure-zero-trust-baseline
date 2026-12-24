# What we wrote. Nothing here comes from Entra ID: the providers are mocked and only their own checks are real.

mock_provider "azurerm" {
  source = "../testing/mocks/azurerm"
}

mock_provider "azuread" {
  source = "../testing/mocks/azuread"
}

variables {
  subscription_id    = "00000000-0000-0000-0000-000000000001"
  tenant_id          = "00000000-0000-0000-0000-0000000000aa"
  emergency_group_id = "00000000-0000-0000-0000-0000000000ee"
  pilot_group_id     = "00000000-0000-0000-0000-0000000000ab"
  foundation = {
    workspace_id            = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-lumen-security/providers/Microsoft.OperationalInsights/workspaces/log-lumen-security"
    admin_accounts_group_id = "00000000-0000-0000-0000-0000000000ac"
    privileged_group_ids    = ["00000000-0000-0000-0000-0000000000f0", "00000000-0000-0000-0000-0000000000f1"]
    pipelines = {
      security = { client_id = "00000000-0000-0000-0000-0000000000a7", object_id = "00000000-0000-0000-0000-0000000000d7" }
      portal   = { client_id = "00000000-0000-0000-0000-0000000000a8", object_id = "00000000-0000-0000-0000-0000000000d8" }
    }
  }
}

run "whole_plan" { # scripts/plan_rules.py reads this plan by its name
  command = plan

  # --- Conditional Access ---

  assert {
    condition     = length(azuread_conditional_access_policy.this) == 6 && !contains([for p in azuread_conditional_access_policy.this : p.state], "enabled")
    error_message = "A new deployment must not switch anything on."
  }

  # try(): a policy with no exclusion at all has to read as "forgot it", not as a crash.
  assert {
    condition     = alltrue([for p in azuread_conditional_access_policy.this : try(p.conditions[0].users[0].excluded_groups == tolist([var.emergency_group_id]) && p.conditions[0].users[0].excluded_users == null && p.conditions[0].users[0].excluded_roles == null, false)])
    error_message = "A policy forgot the emergency accounts, or leaves somebody else out."
  }

  assert {
    condition = { for name, p in azuread_conditional_access_policy.this : name => join(" ", concat(
      p.conditions[0].users[0].included_users, [">"],
      coalescelist(p.conditions[0].applications[0].included_applications, p.conditions[0].applications[0].included_user_actions),
      [for app in coalesce(p.conditions[0].applications[0].excluded_applications, []) : "except ${app}"],
      )) } == {
      CA01 = "All > All"
      CA02 = "All > All"
      CA03 = "> All" # administrators, checked below
      CA04 = "All > 797f4846-ba00-4fd7-ba43-dac1f8f63013"
      CA05 = "All > All"
      CA06 = "All > urn:user:registersecurityinfo"
    }
    error_message = "A sign-in rule covers fewer people or fewer applications than it says."
  }

  assert {
    condition     = [for name, p in azuread_conditional_access_policy.this : name if endswith(coalesce(p.grant_controls[0].authentication_strength_policy_id, "-"), "0004")] == ["CA03", "CA04"]
    error_message = "Administrators, and whoever manages Azure, need MFA that cannot be phished."
  }

  assert {
    condition     = [for name, p in azuread_conditional_access_policy.this : name if try(p.grant_controls[0].built_in_controls == tolist(["block"]), false)] == ["CA01", "CA05"]
    error_message = "Old sign-in methods and device codes are blocked, not asked for MFA."
  }

  assert {
    condition     = azuread_conditional_access_policy.this["CA05"].conditions[0].authentication_flow_transfer_methods == toset(["authenticationTransfer", "deviceCodeFlow"]) && azuread_conditional_access_policy.this["CA01"].conditions[0].client_app_types == tolist(["exchangeActiveSync", "other"])
    error_message = "The two blocks have to block what they say, and nothing else."
  }

  assert {
    condition     = contains(azuread_conditional_access_policy.this["CA03"].conditions[0].users[0].included_groups, var.foundation.admin_accounts_group_id) && length(azuread_conditional_access_policy.this["CA03"].conditions[0].users[0].included_roles) == 14
    error_message = "The strict rule covers the admin accounts as well as the roles: when they ask PIM for the role, they do not have it yet."
  }

  assert {
    condition     = azuread_conditional_access_policy.this["CA03"].session_controls[0].sign_in_frequency == 4 && azuread_conditional_access_policy.this["CA03"].session_controls[0].persistent_browser_mode == "never"
    error_message = "An administrator's session lasts four hours and is not remembered."
  }

  # --- Detections ---

  assert {
    condition     = toset(keys(azurerm_sentinel_alert_rule_scheduled.this)) == toset([for f in fileset(local.folder, "*/query.kql") : dirname(f)]) && length(azurerm_sentinel_alert_rule_scheduled.this) == 6 && alltrue([for r in azurerm_sentinel_alert_rule_scheduled.this : r.enabled])
    error_message = "Every detection in the folder is deployed and switched on."
  }

  assert {
    condition     = alltrue([for r in azurerm_sentinel_alert_rule_scheduled.this : strcontains(r.query, "ingestion_time() > ago(5m)") && r.query_frequency == "PT5M"])
    error_message = "The query and the timetable have to agree. Otherwise events are missed or repeated."
  }

  # The provider accepts T1078.004 and Azure rejects it when it is too late.
  assert {
    condition     = alltrue(flatten([for r in azurerm_sentinel_alert_rule_scheduled.this : [for t in r.techniques : can(regex("^T[0-9]{4}$", t))]]))
    error_message = "Sentinel takes ATT&CK techniques without the part after the dot."
  }

  assert {
    condition     = strcontains(azurerm_sentinel_alert_rule_scheduled.this["emergency-account-used"].query, jsonencode(sort(data.azuread_group.emergency.members)))
    error_message = "The emergency alert has to watch the real accounts."
  }

  assert {
    condition     = strcontains(azurerm_sentinel_alert_rule_scheduled.this["privilege-outside-pim"].query, var.emergency_group_id)
    error_message = "Getting into the emergency group skips every sign-in rule, so it has to be watched too."
  }

  # Azure's log names a pipeline by its client ID, and Entra ID's by its object ID.
  assert {
    condition     = strcontains(azurerm_sentinel_alert_rule_scheduled.this["controls-changed-in-azure"].query, var.foundation.pipelines.security.client_id)
    error_message = "With the wrong ID, every deployment would look like an attack."
  }
}

run "pilot_reaches_only_the_pilot_group" {
  command = plan
  variables {
    rollout = { CA01 = "everyone", CA02 = "pilot", CA03 = "report_only", CA04 = "report_only", CA05 = "report_only", CA06 = "off" }
  }
  assert {
    condition     = azuread_conditional_access_policy.this["CA02"].state == "enabled" && length(azuread_conditional_access_policy.this["CA02"].conditions[0].users[0].included_users) == 0 && azuread_conditional_access_policy.this["CA02"].conditions[0].users[0].included_groups == tolist([var.pilot_group_id])
    error_message = "A pilot is on for the pilot group and for nobody else."
  }
  assert {
    condition     = azuread_conditional_access_policy.this["CA01"].state == "enabled" && azuread_conditional_access_policy.this["CA01"].conditions[0].users[0].included_users == tolist(["All"])
    error_message = "'everyone' has to mean everyone."
  }
}

run "a_policy_that_cannot_be_rehearsed_is_not_rehearsed" {
  command = plan
  variables {
    rollout = { CA01 = "off", CA02 = "off", CA03 = "off", CA04 = "off", CA05 = "off", CA06 = "report_only" }
  }
  expect_failures = [var.rollout]
}

run "a_typo_in_a_phase_is_rejected" {
  command = plan
  variables {
    rollout = { CA01 = "on", CA02 = "off", CA03 = "off", CA04 = "off", CA05 = "off", CA06 = "off" }
  }
  expect_failures = [var.rollout]
}

run "no_policies_without_two_emergency_accounts" {
  command = plan
  override_data {
    target = data.azuread_group.emergency
    values = { members = ["00000000-0000-0000-0000-0000000000e1"], assignable_to_role = true, onpremises_sync_enabled = false, dynamic_membership = [] }
  }
  expect_failures = [azuread_conditional_access_policy.this]
}

run "no_policies_if_an_emergency_account_is_disabled" {
  command = plan
  override_data {
    target = data.azuread_user.emergency
    values = { account_enabled = false, onpremises_sync_enabled = false, user_principal_name = "emergency@contoso.onmicrosoft.com" }
  }
  expect_failures = [azuread_conditional_access_policy.this]
}

run "no_policies_if_anybody_could_join_the_emergency_group" {
  command = plan
  override_data {
    target = data.azuread_group.emergency
    values = { members = ["00000000-0000-0000-0000-0000000000e1", "00000000-0000-0000-0000-0000000000e2"], assignable_to_role = false, onpremises_sync_enabled = false, dynamic_membership = [] }
  }
  expect_failures = [azuread_conditional_access_policy.this]
}

run "no_policies_if_a_rule_fills_the_emergency_group" {
  command = plan
  override_data {
    target = data.azuread_group.emergency
    values = { members = ["00000000-0000-0000-0000-0000000000e1", "00000000-0000-0000-0000-0000000000e2"], assignable_to_role = true, onpremises_sync_enabled = false, dynamic_membership = [{ enabled = true, rule = "user.department -eq \"IT\"" }] }
  }
  expect_failures = [azuread_conditional_access_policy.this]
}

run "no_policies_if_an_emergency_account_comes_from_the_office_server" {
  command = plan
  override_data {
    target = data.azuread_user.emergency
    values = { account_enabled = true, onpremises_sync_enabled = true, user_principal_name = "emergency@contoso.onmicrosoft.com" }
  }
  expect_failures = [azuread_conditional_access_policy.this]
}

run "everything_can_be_switched_off_on_the_bad_day" {
  command = plan
  variables {
    rollout = { CA01 = "off", CA02 = "off", CA03 = "off", CA04 = "off", CA05 = "off", CA06 = "off" }
  }
  override_data {
    target = data.azuread_group.emergency
    values = { members = [], assignable_to_role = true, onpremises_sync_enabled = false, dynamic_membership = [] }
  }
  assert {
    condition     = alltrue([for p in azuread_conditional_access_policy.this : p.state == "disabled"])
    error_message = "Losing the emergency accounts must not stop us from switching the policies off."
  }
}
