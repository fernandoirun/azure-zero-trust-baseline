# What gets out, and how.
#
# With no hosts in allowed_hosts, the portal only needs Entra ID, and Azure has a label for its
# addresses. A network rule is enough, and it is free.
# With the first host, addresses are not enough: names have to be read. That takes a firewall.

locals {
  group    = var.foundation.resource_group_name
  location = var.foundation.location

  firewall = length(var.allowed_hosts) > 0

  subnets = merge(
    {
      app               = { name = "snet-app", range = "10.40.1.0/26" }
      private_endpoints = { name = "snet-private-endpoints", range = "10.40.2.0/27" }
    },
    local.firewall ? {
      firewall            = { name = "AzureFirewallSubnet", range = "10.40.0.0/26" }
      firewall_management = { name = "AzureFirewallManagementSubnet", range = "10.40.0.64/26" }
    } : {},
  )
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-portal"
  resource_group_name = local.group
  location            = local.location
  address_space       = ["10.40.0.0/22"]
}

resource "azurerm_subnet" "this" {
  for_each = local.subnets

  name                 = each.value.name
  resource_group_name  = local.group
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [each.value.range]

  # Azure's own default is now "no", but this provider still sends "yes" if it is not written.
  default_outbound_access_enabled = false

  # Without this, network rules are ignored for private endpoints.
  private_endpoint_network_policies = each.key == "private_endpoints" ? "Enabled" : "Disabled"

  dynamic "delegation" {
    for_each = each.key == "app" ? [1] : []
    content {
      name = "app-service"
      service_delegation {
        name    = "Microsoft.Web/serverFarms"
        actions = ["Microsoft.Network/virtualNetworks/subnets/action"]
      }
    }
  }
}

# --- Network rules: they know addresses ------------------------------------------------

locals {
  any = "*"

  network_rules = {
    app = {
      to-private-endpoints = { direction = "Outbound", priority = 100, access = "Allow", from = local.subnets.app.range, to = local.subnets.private_endpoints.range }
      to-entra-id          = { direction = "Outbound", priority = 110, access = "Allow", from = local.subnets.app.range, to = "AzureActiveDirectory" }
      nothing-else-out     = { direction = "Outbound", priority = 4096, access = "Deny", from = local.any, to = local.any }
    }
    private_endpoints = {
      from-the-app     = { direction = "Inbound", priority = 100, access = "Allow", from = local.subnets.app.range, to = local.subnets.private_endpoints.range }
      nothing-else-in  = { direction = "Inbound", priority = 4096, access = "Deny", from = local.any, to = local.any }
      nothing-else-out = { direction = "Outbound", priority = 4096, access = "Deny", from = local.any, to = local.any }
    }
  }
}

resource "azurerm_network_security_group" "this" {
  for_each = local.network_rules

  name                = "nsg-${replace(each.key, "_", "-")}"
  resource_group_name = local.group
  location            = local.location
}

resource "azurerm_network_security_rule" "this" {
  for_each = merge([for nsg, rules in local.network_rules : { for name, r in rules : "${nsg}/${name}" => merge(r, { nsg = nsg, name = name }) }]...)

  name                        = each.value.name
  resource_group_name         = local.group
  network_security_group_name = azurerm_network_security_group.this[each.value.nsg].name
  direction                   = each.value.direction
  priority                    = each.value.priority
  access                      = each.value.access
  protocol                    = each.value.access == "Allow" ? "Tcp" : "*"
  source_address_prefix       = each.value.from
  source_port_range           = "*"
  destination_address_prefix  = each.value.to
  destination_port_range      = each.value.access == "Allow" ? "443" : "*"
}

# Last to arrive and first to leave: without the route to the firewall already in place, it would be an open door.
resource "azurerm_network_security_rule" "through_the_firewall" {
  count = local.firewall ? 1 : 0

  name                        = "through-the-firewall"
  resource_group_name         = local.group
  network_security_group_name = azurerm_network_security_group.this["app"].name
  direction                   = "Outbound"
  priority                    = 120
  access                      = "Allow"
  protocol                    = "Tcp"
  source_address_prefix       = local.subnets.app.range
  source_port_range           = "*"
  destination_address_prefix  = "Internet"
  destination_port_range      = "443"

  depends_on = [azurerm_subnet_route_table_association.app]
}

resource "azurerm_subnet_network_security_group_association" "this" {
  for_each = local.network_rules

  subnet_id                 = azurerm_subnet.this[each.key].id
  network_security_group_id = azurerm_network_security_group.this[each.key].id
}

# --- Firewall: it knows names. Only when there is a name to know -------------------------

resource "azurerm_public_ip" "firewall" {
  for_each = local.firewall ? toset(["traffic", "management"]) : []

  name                = "pip-firewall-${each.key}"
  resource_group_name = local.group
  location            = local.location
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_firewall_policy" "this" {
  count = local.firewall ? 1 : 0

  name                     = "afwp-portal"
  resource_group_name      = local.group
  location                 = local.location
  sku                      = "Basic"
  threat_intelligence_mode = "Alert" # the most that Basic does
}

resource "azurerm_firewall_policy_rule_collection_group" "names" {
  count = local.firewall ? 1 : 0

  name               = "names"
  firewall_policy_id = azurerm_firewall_policy.this[0].id
  priority           = 100

  # Only application rules. Network rules are read first and would skip the names.
  application_rule_collection {
    name     = "allowed-hosts"
    priority = 100
    action   = "Allow"

    rule {
      name              = "https-by-name"
      source_addresses  = [local.subnets.app.range]
      destination_fqdns = sort(concat(["login.microsoftonline.com"], tolist(var.allowed_hosts)))
      protocols {
        type = "Https"
        port = 443
      }
    }
  }

  # Azure Firewall lets a few of Azure's own hosts through unless somebody says no.
  application_rule_collection {
    name     = "nothing-else"
    priority = 65000
    action   = "Deny"

    rule {
      name              = "deny-all"
      source_addresses  = ["*"]
      destination_fqdns = ["*"]
      protocols {
        type = "Https"
        port = 443
      }
      protocols {
        type = "Http"
        port = 80
      }
    }
  }
}

resource "azurerm_firewall" "this" {
  count = local.firewall ? 1 : 0

  name                = "afw-portal"
  resource_group_name = local.group
  location            = local.location
  sku_name            = "AZFW_VNet"
  sku_tier            = "Basic"
  firewall_policy_id  = azurerm_firewall_policy.this[0].id

  ip_configuration {
    name                 = "traffic"
    subnet_id            = azurerm_subnet.this["firewall"].id
    public_ip_address_id = azurerm_public_ip.firewall["traffic"].id
  }

  management_ip_configuration {
    name                 = "management"
    subnet_id            = azurerm_subnet.this["firewall_management"].id
    public_ip_address_id = azurerm_public_ip.firewall["management"].id
  }

  depends_on = [azurerm_firewall_policy_rule_collection_group.names]
}

resource "azurerm_route_table" "app" {
  count = local.firewall ? 1 : 0

  name                          = "rt-app"
  resource_group_name           = local.group
  location                      = local.location
  bgp_route_propagation_enabled = false
}

resource "azurerm_route" "through_the_firewall" {
  count = local.firewall ? 1 : 0

  name                   = "through-the-firewall"
  resource_group_name    = local.group
  route_table_name       = azurerm_route_table.app[0].name
  address_prefix         = "0.0.0.0/0"
  next_hop_type          = "VirtualAppliance"
  next_hop_in_ip_address = azurerm_firewall.this[0].ip_configuration[0].private_ip_address
}

resource "azurerm_subnet_route_table_association" "app" {
  count = local.firewall ? 1 : 0

  subnet_id      = azurerm_subnet.this["app"].id
  route_table_id = azurerm_route_table.app[0].id

  depends_on = [azurerm_route.through_the_firewall]
}
