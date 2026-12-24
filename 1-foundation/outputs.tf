# What the other two layers need to know. They receive it as plain variables: giving them
# access to this layer's state would give them everything in it.

output "for_security" {
  description = "Values for 2-security."
  value = {
    workspace_id            = azurerm_log_analytics_workspace.security.id
    admin_accounts_group_id = azuread_group.admin_accounts.object_id
    privileged_group_ids = sort(concat(
      [for g in azuread_group_without_members.tier : g.object_id],
      [azuread_group.approvers.object_id, azuread_group.admin_accounts.object_id],
    ))
    pipelines = { for name, p in azuread_service_principal.pipeline : name => { client_id = p.client_id, object_id = p.object_id } }
  }
}

output "for_portal" {
  description = "Values for 3-portal."
  value = {
    workspace_id        = azurerm_log_analytics_workspace.security.id
    resource_group_name = azurerm_resource_group.this["portal"].name
    location            = var.location
    portal = {
      name               = local.portal_name
      client_id          = azuread_application.portal.client_id
      identity_id        = azurerm_user_assigned_identity.portal.id
      identity_client_id = azurerm_user_assigned_identity.portal.client_id
    }
  }
}

output "guardrails" {
  description = "Every guardrail and whether it already blocks."
  value = { for name, g in local.guardrails : name => {
    source     = g.source
    definition = basename(azurerm_subscription_policy_assignment.guardrail[name].policy_definition_id)
    parameters = coalesce(azurerm_subscription_policy_assignment.guardrail[name].parameters, "{}")
    blocks     = azurerm_subscription_policy_assignment.guardrail[name].enforce
  } }
}
