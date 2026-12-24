# What is connected to what. Here the mocks fill in the IDs already in the plan, so only IDs are
# compared: in this mode a yes/no value that nobody wrote would come out as "no" and look safe.

mock_provider "azurerm" {
  source          = "../testing/mocks/azurerm"
  override_during = plan
}

# Azure's firewall only accepts subnets with these exact names, and the provider checks it.
override_resource {
  target          = azurerm_subnet.this["firewall"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/AzureFirewallSubnet" }
}

override_resource {
  target          = azurerm_subnet.this["firewall_management"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/AzureFirewallManagementSubnet" }
}

override_resource {
  target          = azurerm_subnet.this["app"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/snet-app" }
}

override_resource {
  target          = azurerm_subnet.this["private_endpoints"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg/providers/Microsoft.Network/virtualNetworks/vnet/subnets/snet-private-endpoints" }
}

override_resource {
  target          = azurerm_network_security_group.this["app"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg/providers/Microsoft.Network/networkSecurityGroups/nsg-app" }
}

override_resource {
  target          = azurerm_network_security_group.this["private_endpoints"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg/providers/Microsoft.Network/networkSecurityGroups/nsg-private-endpoints" }
}

# With the same ID for both zones, a name in the wrong one would not show.
override_resource {
  target          = azurerm_private_dns_zone.this["vault"]
  override_during = plan
  values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg/providers/Microsoft.Network/privateDnsZones/privatelink.vaultcore.azure.net" }
}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000001"
  tenant_id       = "00000000-0000-0000-0000-0000000000aa"
  allowed_hosts   = ["api.supplier.example"]
  foundation = {
    workspace_id        = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-lumen-security/providers/Microsoft.OperationalInsights/workspaces/log-lumen-security"
    resource_group_name = "rg-lumen-portal"
    location            = "francecentral"
    portal = {
      name               = "app-lumen-portal-abc123"
      client_id          = "00000000-0000-0000-0000-0000000000d2"
      identity_id        = "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-lumen-identity/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-lumen-portal"
      identity_client_id = "00000000-0000-0000-0000-0000000000a2"
    }
  }
}

run "wiring" {
  command = plan

  assert {
    condition     = azurerm_linux_web_app.this.virtual_network_subnet_id == azurerm_subnet.this["app"].id
    error_message = "The portal is not on its own subnet, so no network rule applies to it."
  }

  assert {
    condition     = { for name, a in azurerm_subnet_network_security_group_association.this : a.subnet_id => a.network_security_group_id } == { for name in ["app", "private_endpoints"] : azurerm_subnet.this[name].id => azurerm_network_security_group.this[name].id }
    error_message = "Each subnet has to have its own network rules attached."
  }

  assert {
    condition     = one(azurerm_subnet_route_table_association.app).subnet_id == azurerm_subnet.this["app"].id && one(azurerm_subnet_route_table_association.app).route_table_id == one(azurerm_route_table.app).id && one(azurerm_route.through_the_firewall).next_hop_in_ip_address == one(azurerm_firewall.this).ip_configuration[0].private_ip_address
    error_message = "The portal's way out has to lead to the firewall."
  }

  assert {
    condition     = { for name, e in azurerm_private_endpoint.this : name => e.private_service_connection[0].private_connection_resource_id } == { vault = azurerm_key_vault.this.id, blob = azurerm_storage_account.this.id } && alltrue([for e in azurerm_private_endpoint.this : e.subnet_id == azurerm_subnet.this["private_endpoints"].id])
    error_message = "Each private door has to lead to its own data."
  }

  assert {
    condition = (
      alltrue([for name, e in azurerm_private_endpoint.this : e.private_dns_zone_group[0].private_dns_zone_ids == tolist([azurerm_private_dns_zone.this[name].id])])
      && toset(keys(azurerm_private_dns_zone_virtual_network_link.this)) == toset(["blob", "vault"])
    )
    error_message = "Each private door needs its name in its own zone, and the network has to be able to read it."
  }

  assert {
    condition     = alltrue([for d in azurerm_monitor_diagnostic_setting.this : d.log_analytics_workspace_id == var.foundation.workspace_id])
    error_message = "All the logs go to the same place."
  }
}
