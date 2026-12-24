# The portal's own identity: how people sign in to it, and what it may read.
# It is here, and not in 3-portal, because creating it takes permissions a pipeline must not have.

locals {
  portal_name = "app-${var.company}-portal-${local.suffix}"
  issuer      = "https://login.microsoftonline.com/${var.tenant_id}/v2.0"
}

resource "azurerm_user_assigned_identity" "portal" {
  name                = "id-${var.company}-portal"
  resource_group_name = azurerm_resource_group.this["identity"].name
  location            = var.location
}

resource "azuread_application" "portal" {
  display_name     = "Portal (${var.company})"
  sign_in_audience = "AzureADMyOrg"

  web {
    redirect_uris = ["https://${local.portal_name}.azurewebsites.net/.auth/login/aad/callback"]

    implicit_grant {
      id_token_issuance_enabled     = true # App Service asks for "code id_token"
      access_token_issuance_enabled = false
    }
  }

  # Enough to know who is signing in. Nothing that reads the directory.
  required_resource_access {
    resource_app_id = "00000003-0000-0000-c000-000000000000" # Microsoft Graph

    dynamic "resource_access" {
      for_each = {
        openid  = "37f7f235-527c-4136-accd-4a02d197296e"
        profile = "14dad69e-099b-42c9-810b-d002981feec1"
        email   = "64a6cdd6-aab1-4aaf-94b8-3cc8405e90d0"
      }
      content {
        id   = resource_access.value
        type = "Scope"
      }
    }
  }
}

resource "azuread_service_principal" "portal" {
  client_id                    = azuread_application.portal.client_id
  app_role_assignment_required = true # being in the company is not enough: you have to be in the group
}

resource "azuread_app_role_assignment" "portal_users" {
  app_role_id         = "00000000-0000-0000-0000-000000000000" # "default access"
  principal_object_id = var.portal_users_group_id
  resource_object_id  = azuread_service_principal.portal.object_id
}

# Whoever has to be assigned cannot consent for themselves. The company does it once, for everybody.
resource "azuread_service_principal_delegated_permission_grant" "portal" {
  service_principal_object_id          = azuread_service_principal.portal.object_id
  resource_service_principal_object_id = data.azuread_service_principal.graph.object_id
  claim_values                         = ["openid", "profile", "email"]
}

# Instead of a client secret: the portal proves who it is with its managed identity.
resource "azuread_application_federated_identity_credential" "portal" {
  application_id = azuread_application.portal.id
  display_name   = "managed-identity"
  issuer         = local.issuer
  audiences      = ["api://AzureADTokenExchange"]
  subject        = azurerm_user_assigned_identity.portal.principal_id # its principal ID, not its client ID
}

# Given here, over the portal's resource group, so that no pipeline needs the right to give out roles.
resource "azurerm_role_assignment" "portal_data" {
  for_each = toset(["Key Vault Secrets User", "Storage Blob Data Contributor"])

  scope                = azurerm_resource_group.this["portal"].id
  role_definition_name = each.key
  principal_id         = azurerm_user_assigned_identity.portal.principal_id
  principal_type       = "ServicePrincipal"
}
