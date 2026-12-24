locals {
  subscription = "/subscriptions/${var.subscription_id}"

  # Storage, vault and web app names are unique across all of Azure.
  suffix = substr(sha256(var.subscription_id), 0, 6)
}

# One group per owner. What a pipeline may do outside its own is written one by one in pipelines.tf.
resource "azurerm_resource_group" "this" {
  for_each = toset(["state", "identity", "security", "portal"])

  name     = "rg-${var.company}-${each.key}"
  location = var.location
}

# --- Terraform state -------------------------------------------------------------
# Whoever reads the state reads the whole infrastructure, and whoever writes it can change it.

resource "azurerm_storage_account" "state" {
  name                     = "st${var.company}state${local.suffix}"
  resource_group_name      = azurerm_resource_group.this["state"].name
  location                 = var.location
  account_tier             = "Standard"
  account_replication_type = "ZRS"

  # Reachable from the Internet, but with no key to steal: only Entra ID opens it.
  public_network_access             = "Enabled"
  shared_access_key_enabled         = false
  default_to_oauth_authentication   = true
  local_user_enabled                = false
  allow_nested_items_to_be_public   = false
  infrastructure_encryption_enabled = true
  min_tls_version                   = "TLS1_2"

  blob_properties {
    versioning_enabled = true
    delete_retention_policy {
      days = 30
    }
    container_delete_retention_policy {
      days = 30
    }
  }
}

resource "azurerm_storage_container" "state" {
  for_each = toset(["foundation", "security", "portal"])

  name               = each.key
  storage_account_id = azurerm_storage_account.state.id
}
