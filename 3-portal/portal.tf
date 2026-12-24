# The portal. Its page is on the Internet on purpose, with Entra ID in front of every request:
# being inside a network proves nothing about who you are.

locals {
  # A name App Service knows: it signs the login with the managed identity instead of a secret.
  sign_in_without_secret = "OVERRIDE_USE_MI_FIC_ASSERTION_CLIENTID"
}

resource "azurerm_service_plan" "this" {
  name                = "asp-portal"
  resource_group_name = local.group
  location            = local.location
  os_type             = "Linux"
  sku_name            = "B1"
}

resource "azurerm_linux_web_app" "this" {
  name                = var.foundation.portal.name
  resource_group_name = local.group
  location            = local.location
  service_plan_id     = azurerm_service_plan.this.id
  https_only          = true

  virtual_network_subnet_id       = azurerm_subnet.this["app"].id
  key_vault_reference_identity_id = var.foundation.portal.identity_id

  # No publishing passwords. The provider turns both on if they are not written.
  ftp_publish_basic_authentication_enabled       = false
  webdeploy_publish_basic_authentication_enabled = false

  identity {
    type         = "UserAssigned"
    identity_ids = [var.foundation.portal.identity_id]
  }

  site_config {
    ftps_state                        = "Disabled"
    http2_enabled                     = true
    minimum_tls_version               = "1.2"
    scm_minimum_tls_version           = "1.2"
    scm_ip_restriction_default_action = "Deny" # the publishing site is closed to everybody
    vnet_route_all_enabled            = true   # without this, the network rules never see the traffic

    application_stack {
      python_version = "3.13"
    }
  }

  auth_settings_v2 {
    auth_enabled           = true
    require_authentication = true
    require_https          = true
    unauthenticated_action = "RedirectToLoginPage"
    default_provider       = "azureactivedirectory"

    active_directory_v2 {
      client_id                  = var.foundation.portal.client_id
      tenant_auth_endpoint       = "https://login.microsoftonline.com/${var.tenant_id}/v2.0"
      client_secret_setting_name = local.sign_in_without_secret
      allowed_applications       = [var.foundation.portal.client_id]
    }

    login {
      token_store_enabled = false
    }
  }

  app_settings = {
    (local.sign_in_without_secret) = var.foundation.portal.identity_client_id
    AZURE_CLIENT_ID                = var.foundation.portal.identity_client_id
    KEY_VAULT_URI                  = azurerm_key_vault.this.vault_uri
    BLOB_ENDPOINT                  = azurerm_storage_account.this.primary_blob_endpoint
  }

  # First the walls, then the portal.
  depends_on = [
    azurerm_network_security_rule.this,
    azurerm_private_dns_zone_virtual_network_link.this,
    azurerm_private_endpoint.this,
    azurerm_subnet_network_security_group_association.this,
    azurerm_subnet_route_table_association.app,
  ]
}

resource "azurerm_monitor_diagnostic_setting" "this" {
  for_each = merge(
    {
      portal = { id = azurerm_linux_web_app.this.id, logs = ["AppServiceAuditLogs", "AppServiceAuthenticationLogs", "AppServiceHTTPLogs"] }
      vault  = { id = azurerm_key_vault.this.id, logs = ["AuditEvent"] }
      files  = { id = "${azurerm_storage_account.this.id}/blobServices/default", logs = ["StorageDelete", "StorageRead", "StorageWrite"] }
    },
    local.firewall ? {
      firewall = { id = azurerm_firewall.this[0].id, logs = ["AZFWApplicationRule", "AZFWNetworkRule", "AZFWThreatIntel"] }
    } : {},
  )

  name                           = "to-sentinel"
  target_resource_id             = each.value.id
  log_analytics_workspace_id     = var.foundation.workspace_id
  log_analytics_destination_type = each.key == "firewall" ? "Dedicated" : null

  dynamic "enabled_log" {
    for_each = toset(each.value.logs)
    content {
      category = enabled_log.value
    }
  }
}
