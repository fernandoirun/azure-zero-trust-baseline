# What we wrote. Nothing here comes from Azure: the providers are mocked and only their own checks are real.
# A value we forgot to write stays unknown and the test fails, which is what we want.

mock_provider "azurerm" {
  source = "../testing/mocks/azurerm"
}

mock_provider "azuread" {
  source = "../testing/mocks/azuread"
}

# Each group with its own ID. Otherwise all of them get the same one and tier 0 looks like tier 2.
override_resource {
  target          = azuread_group_without_members.tier["tier0"]
  override_during = plan
  values          = { object_id = "00000000-0000-0000-0000-0000000000f0" }
}

override_resource {
  target          = azuread_group_without_members.tier["tier1"]
  override_during = plan
  values          = { object_id = "00000000-0000-0000-0000-0000000000f1" }
}

override_resource {
  target          = azuread_group_without_members.tier["tier2"]
  override_during = plan
  values          = { object_id = "00000000-0000-0000-0000-0000000000f2" }
}

override_resource {
  target          = azuread_group.approvers
  override_during = plan
  values          = { object_id = "00000000-0000-0000-0000-0000000000f8" }
}

override_resource {
  target          = azuread_group.admin_accounts
  override_during = plan
  values          = { object_id = "00000000-0000-0000-0000-0000000000f9" }
}

variables {
  subscription_id       = "00000000-0000-0000-0000-000000000001"
  tenant_id             = "00000000-0000-0000-0000-0000000000aa"
  portal_users_group_id = "00000000-0000-0000-0000-0000000000bb"
  security_email        = "security@lumenelectrical.example"
  setup_app             = { client_id = "00000000-0000-0000-0000-0000000000cc", certificate_path = "setup.pfx" }
  emergency_account_ids = ["00000000-0000-0000-0000-0000000000e1", "00000000-0000-0000-0000-0000000000e2"]
  github                = { owner = "example", owner_id = 1234, repo = "infrastructure", repo_id = 5678 }
  admins = {
    tier0 = ["10000000-0000-0000-0000-000000000001", "10000000-0000-0000-0000-000000000002"]
    tier1 = ["10000000-0000-0000-0000-000000000011"]
    tier2 = ["10000000-0000-0000-0000-000000000021"]
  }
}

run "whole_plan" { # scripts/plan_rules.py reads this plan by its name
  command = plan

  # --- Administrators ---

  assert {
    condition = { for p in azuread_group_role_management_policy.tier : "${p.group_id} ${p.role_id}" => p.activation_rules[0].maximum_duration } == {
      for tier, max in { tier0 = "PT1H", tier1 = "PT4H", tier2 = "PT8H" } : "${azuread_group_without_members.tier[tier].object_id} member" => max
    }
    error_message = "The more a tier can do, the less it lasts: 1, 4 and 8 hours."
  }

  assert {
    condition     = alltrue([for p in azuread_group_role_management_policy.tier : p.activation_rules[0].require_justification && p.activation_rules[0].require_multifactor_authentication])
    error_message = "Every activation needs MFA and a reason."
  }

  assert {
    condition = (
      azuread_group_role_management_policy.tier["tier0"].activation_rules[0].require_approval
      && one(azuread_group_role_management_policy.tier["tier0"].activation_rules[0].approval_stage[0].primary_approver).object_id == azuread_group.approvers.object_id
      && azuread_group.approvers.members == var.admins.tier0
    )
    error_message = "Tier 0 needs the approval of another tier 0 administrator."
  }

  assert {
    condition     = alltrue([for p in azuread_group_role_management_policy.tier : p.active_assignment_rules[0].expiration_required && p.active_assignment_rules[0].expire_after == "P15D"])
    error_message = "Nobody stays in an admin group for good."
  }

  assert {
    condition     = alltrue([for owners in concat([for g in azuread_group_without_members.tier : g.owners], [azuread_group.approvers.owners, azuread_group.admin_accounts.owners]) : owners == var.emergency_account_ids])
    error_message = "An owner can put people in the group. Only the emergency accounts may be one."
  }

  assert {
    condition = toset([for e in azuread_privileged_access_group_eligibility_schedule.admin : "${e.group_id} ${e.principal_id}"]) == toset(flatten([
      for tier, people in var.admins : [for id in people : "${azuread_group_without_members.tier[tier].object_id} ${id}"]
    ]))
    error_message = "Somebody can ask for a tier that is not theirs."
  }

  assert {
    condition     = azuread_group.admin_accounts.members == setunion(var.admins.tier0, var.admins.tier1, var.admins.tier2)
    error_message = "Every administrator has to be in the group Conditional Access looks at."
  }

  # --- Pipelines ---

  assert {
    condition = { for name, c in azuread_application_federated_identity_credential.pipeline : name => c.subject } == {
      portal   = "repo:example@1234/infrastructure@5678:environment:portal:ref:refs/heads/main"
      security = "repo:example@1234/infrastructure@5678:environment:security:ref:refs/heads/main"
    }
    error_message = "Each identity belongs to one environment and the main branch of one repository, named by its permanent IDs."
  }

  assert {
    condition     = toset([for g in local.graph_grants : "${g.pipeline}: ${g.role}"]) == toset(["security: Directory.Read.All", "security: Policy.Read.All", "security: Policy.ReadWrite.ConditionalAccess"])
    error_message = "The pipelines' permissions in Entra ID changed. Can one of them now give itself more?"
  }

  assert {
    condition     = toset([for r in azurerm_role_assignment.pipeline : r.role_definition_name]) == toset(["Contributor", "Managed Identity Operator", "Microsoft Sentinel Contributor"])
    error_message = "The pipelines' roles in Azure changed. Can one of them now give out roles?"
  }

  # --- The portal's sign-in ---

  assert {
    condition     = azuread_service_principal.portal.app_role_assignment_required && azuread_app_role_assignment.portal_users.principal_object_id == var.portal_users_group_id
    error_message = "Being in the company is not enough to open the portal: you have to be in the group."
  }

  assert {
    condition     = azuread_application.portal.sign_in_audience == "AzureADMyOrg" && !azuread_application.portal.web[0].implicit_grant[0].access_token_issuance_enabled
    error_message = "The portal is for this company only."
  }

  assert {
    condition     = azuread_service_principal_delegated_permission_grant.portal.claim_values == toset(["email", "openid", "profile"])
    error_message = "Without the company's consent nobody can sign in, and the portal needs no more than who is signing in."
  }

  # --- State, logs and guardrails ---

  assert {
    condition     = toset([for l in azurerm_monitor_aad_diagnostic_setting.entra.enabled_log : l.category]) == toset(["AuditLogs", "ServicePrincipalSignInLogs", "SignInLogs"])
    error_message = "Whoever investigates needs these three logs. A misspelt name is not an error until Azure sees it."
  }

  assert {
    condition     = contains([for l in azurerm_monitor_diagnostic_setting.azure.enabled_log : l.category], "Administrative")
    error_message = "Without the Administrative log nobody sees a change made by hand."
  }

  assert {
    condition     = contains([for l in azurerm_monitor_diagnostic_setting.state.enabled_log : l.category], "StorageRead")
    error_message = "Somebody read the whole infrastructure and there is no trace."
  }

  assert {
    condition = toset([for a in azurerm_monitor_activity_log_alert.last_resort : a.criteria[0].operation_name if a.enabled]) == toset([
      "Microsoft.Insights/diagnosticSettings/delete", "Microsoft.Insights/diagnosticSettings/write",
      "Microsoft.OperationalInsights/workspaces/delete", "Microsoft.SecurityInsights/onboardingStates/delete",
      "Microsoft.SecurityInsights/alertRules/delete", "Microsoft.SecurityInsights/alertRules/write",
      "Microsoft.SecurityInsights/automationRules/write", "Microsoft.Insights/activityLogAlerts/delete",
      "Microsoft.Insights/scheduledQueryRules/delete", "Microsoft.Insights/scheduledQueryRules/write",
      "Microsoft.Insights/scheduledQueryRules/disable/action",
    ])
    error_message = "Somebody has to hear about it if the logs are cut or the detections are touched, even by a pipeline."
  }

  assert {
    condition     = azurerm_monitor_scheduled_query_rules_alert_v2.bell["a-detection-fired"].criteria[0].query == "SecurityAlert" && azurerm_monitor_scheduled_query_rules_alert_v2.bell["a-detection-fired"].evaluation_frequency == "PT5M"
    error_message = "A detection nobody hears about is not a detection."
  }

  assert {
    condition     = strcontains(azurerm_monitor_scheduled_query_rules_alert_v2.bell["entra-went-quiet"].criteria[0].query, "Events == 0")
    error_message = "If Entra ID's logs stop, the silence is the only sign."
  }

  assert {
    condition     = can(regex("^20[0-9]{2}-[01][0-9]-01T00:00:00Z$", azurerm_consumption_budget_subscription.this.time_period[0].start_date)) && startswith(azurerm_consumption_budget_subscription.this.time_period[0].start_date, substr(plantimestamp(), 0, 7))
    error_message = "Azure refuses a budget that starts in a month that is over."
  }

  assert {
    condition     = length(azurerm_subscription_policy_assignment.guardrail) == 8 && alltrue([for g in azurerm_subscription_policy_assignment.guardrail : g.enforce == false])
    error_message = "Every guardrail starts by reporting, not by blocking."
  }

  assert {
    condition     = toset([for name, g in azurerm_subscription_policy_assignment.guardrail : name if !strcontains(coalesce(g.parameters, "-"), "\"effect\":{\"value\":\"Deny\"}")]) == toset(["no-public-ip-on-machines", "vault-logs"])
    error_message = "A guardrail with another effect can be enforced and still block nothing."
  }

  # --- What the other layers receive ---

  assert {
    condition     = output.for_security.admin_accounts_group_id == azuread_group.admin_accounts.object_id && output.for_security.privileged_group_ids == tolist([for n in ["f0", "f1", "f2", "f8", "f9"] : "00000000-0000-0000-0000-0000000000${n}"])
    error_message = "The alerts would stop watching one of the groups that give power."
  }
}

run "guardrails_go_up_one_by_one" {
  command = plan
  variables {
    enforced_guardrails = ["storage-no-keys"]
  }
  assert {
    condition     = [for name, g in azurerm_subscription_policy_assignment.guardrail : name if g.enforce] == ["storage-no-keys"]
    error_message = "Only the guardrail in the list may block."
  }
}

run "a_guardrail_that_only_reports_cannot_be_enforced" {
  command = plan
  variables {
    enforced_guardrails = ["vault-logs"]
  }
  expect_failures = [var.enforced_guardrails]
}

run "one_tier_0_administrator_is_not_enough" {
  command = plan
  variables {
    admins = { tier0 = ["10000000-0000-0000-0000-000000000001"], tier1 = [], tier2 = [] }
  }
  expect_failures = [var.admins]
}

run "nobody_is_in_two_tiers_with_the_same_account" {
  command = plan
  variables {
    admins = {
      tier0 = ["10000000-0000-0000-0000-000000000001", "10000000-0000-0000-0000-000000000002"]
      tier1 = ["10000000-0000-0000-0000-000000000001"]
      tier2 = []
    }
  }
  expect_failures = [var.admins]
}
