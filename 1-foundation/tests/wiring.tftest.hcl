# What is connected to what. Here the mocks fill in the IDs already in the plan, so only IDs are
# compared: in this mode a yes/no value that nobody wrote would come out as "no" and look safe.

mock_provider "azurerm" {
  source          = "../testing/mocks/azurerm"
  override_during = plan
}

mock_provider "azuread" {
  source          = "../testing/mocks/azuread"
  override_during = plan
}

override_resource {
  target          = azurerm_resource_group.this["portal"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-lumen-portal" }
}

override_resource {
  target          = azurerm_resource_group.this["security"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-lumen-security" }
}

override_resource {
  target          = azurerm_storage_container.state["security"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-lumen-state/providers/Microsoft.Storage/storageAccounts/st/blobServices/default/containers/security" }
}

override_resource {
  target          = azurerm_storage_container.state["portal"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-lumen-state/providers/Microsoft.Storage/storageAccounts/st/blobServices/default/containers/portal" }
}

# With the same ID for both pipelines, a crossed wire would not show.
override_resource {
  target          = azuread_application.pipeline["security"]
  override_during = plan
  values          = { id = "/applications/00000000-0000-0000-0000-0000000000d5", client_id = "00000000-0000-0000-0000-0000000000d6" }
}

override_resource {
  target          = azuread_service_principal.pipeline["security"]
  override_during = plan
  values          = { object_id = "00000000-0000-0000-0000-0000000000d7" }
}

override_resource {
  target          = azuread_service_principal.pipeline["portal"]
  override_during = plan
  values          = { object_id = "00000000-0000-0000-0000-0000000000d8" }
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

run "wiring" {
  command = plan

  assert {
    condition = { for name, r in azurerm_role_assignment.tier : name => r.scope } == {
      "tier0/Owner"                         = "/subscriptions/${var.subscription_id}"
      "tier0/Storage Blob Data Contributor" = azurerm_storage_account.state.id
      "tier1/Contributor"                   = azurerm_resource_group.this["portal"].id
      "tier1/Microsoft Sentinel Responder"  = azurerm_resource_group.this["security"].id
    }
    error_message = "A tier reaches further than its own things."
  }

  assert {
    condition = alltrue(concat(
      [for name, c in azuread_application_federated_identity_credential.pipeline : c.application_id == azuread_application.pipeline[name].id],
      [for name, p in azuread_service_principal.pipeline : p.client_id == azuread_application.pipeline[name].client_id],
      [for name, r in azurerm_role_assignment.pipeline : r.principal_id == azuread_service_principal.pipeline[split("/", name)[0]].object_id],
      [for name, g in azuread_app_role_assignment.pipeline : g.principal_object_id == azuread_service_principal.pipeline["security"].object_id],
      [azurerm_role_assignment.portal_sends_logs.principal_id == azuread_service_principal.pipeline["portal"].object_id],
      [azuread_application_federated_identity_credential.portal.application_id == azuread_application.portal.id],
    ))
    error_message = "An identity got what belongs to another."
  }

  assert {
    condition = { for name, r in azurerm_role_assignment.pipeline : name => r.scope } == {
      "portal/Contributor"                      = azurerm_resource_group.this["portal"].id
      "portal/Managed Identity Operator"        = azurerm_user_assigned_identity.portal.id
      "security/Microsoft Sentinel Contributor" = azurerm_resource_group.this["security"].id
    }
    error_message = "A pipeline reaches further than its own resource group."
  }

  assert {
    condition     = alltrue([for name, r in azurerm_role_assignment.pipeline_state : endswith(r.scope, "/containers/${name}") && r.principal_id == azuread_service_principal.pipeline[name].object_id])
    error_message = "Each pipeline may only touch its own state."
  }

  assert {
    condition     = alltrue([for r in azurerm_role_assignment.portal_data : r.scope == azurerm_resource_group.this["portal"].id && r.principal_id == azurerm_user_assigned_identity.portal.principal_id])
    error_message = "The portal's identity may only read what is in the portal's own group."
  }

  assert {
    condition     = azuread_application_federated_identity_credential.portal.subject == azurerm_user_assigned_identity.portal.principal_id && azuread_application_federated_identity_credential.portal.issuer == "https://login.microsoftonline.com/${var.tenant_id}/v2.0"
    error_message = "The subject is the identity's principal ID. With its client ID everything deploys and nobody can sign in."
  }

  assert {
    condition     = azurerm_role_assignment.portal_sends_logs.scope == azurerm_log_analytics_workspace.security.id && azurerm_role_assignment.portal_sends_logs.role_definition_id == azurerm_role_definition.log_sender.role_definition_resource_id
    error_message = "The portal may send logs, and nothing else."
  }

  assert {
    condition     = azurerm_resource_policy_exemption.state.resource_id == azurerm_storage_account.state.id && azurerm_resource_policy_exemption.state.expires_on != null
    error_message = "The exemption covers one account and has an end date."
  }
}
