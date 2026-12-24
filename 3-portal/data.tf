# The portal's files and secrets. No key opens them and no public address leads to them.

locals {
  suffix = substr(sha256(var.subscription_id), 0, 6)
}

resource "azurerm_key_vault" "this" {
  # Empty today: nothing here has a password. It is ready for the first API key a supplier sends,
  # so that it never sits in a settings file.
  name                = "kv-portal-${local.suffix}"
  resource_group_name = local.group
  location            = local.location
  tenant_id           = var.tenant_id
  sku_name            = "standard"

  rbac_authorization_enabled    = true
  purge_protection_enabled      = true
  soft_delete_retention_days    = 90
  public_network_access_enabled = false

  # Second lock: if somebody opens the first one, this still says no.
  network_acls {
    default_action = "Deny"
    bypass         = "None"
  }
}

resource "azurerm_storage_account" "this" {
  name                     = "stportal${local.suffix}"
  resource_group_name      = local.group
  location                 = local.location
  account_tier             = "Standard"
  account_replication_type = "LRS"

  public_network_access             = "Disabled"
  shared_access_key_enabled         = false
  local_user_enabled                = false
  default_to_oauth_authentication   = true
  allow_nested_items_to_be_public   = false
  allowed_copy_scope                = "PrivateLink"
  infrastructure_encryption_enabled = true
  min_tls_version                   = "TLS1_2"

  network_rules {
    default_action = "Deny"
    bypass         = ["None"]
  }

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 14
    }
    container_delete_retention_policy {
      days = 14
    }
  }
}

resource "azurerm_storage_container" "documents" {
  name               = "documents"
  storage_account_id = azurerm_storage_account.this.id
}

# --- The private way in ----------------------------------------------------------------

locals {
  private = {
    vault = { id = azurerm_key_vault.this.id, zone = "privatelink.vaultcore.azure.net" }
    blob  = { id = azurerm_storage_account.this.id, zone = "privatelink.blob.core.windows.net" }
  }
}

resource "azurerm_private_dns_zone" "this" {
  for_each = local.private

  name                = each.value.zone
  resource_group_name = local.group
}

resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  for_each = local.private

  name                = "link-${each.key}"
  private_dns_zone_id = azurerm_private_dns_zone.this[each.key].id
  virtual_network_id  = azurerm_virtual_network.this.id
}

resource "azurerm_private_endpoint" "this" {
  for_each = local.private

  name                = "pe-${each.key}"
  resource_group_name = local.group
  location            = local.location
  subnet_id           = azurerm_subnet.this["private_endpoints"].id

  private_service_connection {
    name                           = each.key
    private_connection_resource_id = each.value.id
    subresource_names              = [each.key]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = [azurerm_private_dns_zone.this[each.key].id]
  }
}
