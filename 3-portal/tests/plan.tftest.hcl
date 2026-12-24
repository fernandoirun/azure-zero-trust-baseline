# What we wrote. Nothing here comes from Azure: the provider is mocked and only its own checks are real.
# A value we forgot to write stays unknown and the test fails, which is what we want.

mock_provider "azurerm" {
  source = "../testing/mocks/azurerm"
}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000001"
  tenant_id       = "00000000-0000-0000-0000-0000000000aa"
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

run "whole_plan" { # scripts/plan_rules.py reads this plan by its name
  command = plan

  # --- What gets out ---

  assert {
    condition     = toset([for r in azurerm_network_security_rule.this : "${r.network_security_group_name} ${r.direction} ${r.source_address_prefix} > ${r.destination_address_prefix}:${r.destination_port_range} ${r.protocol}" if r.access == "Allow"]) == toset(["nsg-app Outbound 10.40.1.0/26 > 10.40.2.0/27:443 Tcp", "nsg-app Outbound 10.40.1.0/26 > AzureActiveDirectory:443 Tcp", "nsg-private-endpoints Inbound 10.40.1.0/26 > 10.40.2.0/27:443 Tcp"])
    error_message = "Only three things are allowed: the app to its data, the app to Entra ID, and the data to hear the app."
  }

  assert {
    condition     = toset([for r in azurerm_network_security_rule.this : "${r.network_security_group_name} ${r.direction}" if r.access == "Deny" && r.priority == 4096 && r.protocol == "*" && r.source_address_prefix == "*" && r.destination_address_prefix == "*" && r.destination_port_range == "*"]) == toset(["nsg-app Outbound", "nsg-private-endpoints Inbound", "nsg-private-endpoints Outbound"])
    error_message = "Each list of network rules has to end by denying everything else."
  }

  assert {
    condition     = alltrue([for s in azurerm_subnet.this : s.default_outbound_access_enabled == false]) && azurerm_subnet.this["private_endpoints"].private_endpoint_network_policies == "Enabled"
    error_message = "No subnet gets a free way out, and the rules also apply to private endpoints."
  }

  assert {
    condition     = length(azurerm_firewall.this) == 0 && length(azurerm_public_ip.firewall) == 0 && length(azurerm_network_security_rule.through_the_firewall) == 0
    error_message = "With no other company to talk to, there is no firewall to pay for."
  }

  # --- Who gets in ---

  assert {
    condition     = azurerm_linux_web_app.this.auth_settings_v2[0].auth_enabled && azurerm_linux_web_app.this.auth_settings_v2[0].require_authentication && azurerm_linux_web_app.this.auth_settings_v2[0].unauthenticated_action == "RedirectToLoginPage" && azurerm_linux_web_app.this.auth_settings_v2[0].excluded_paths == null
    error_message = "Every page of the portal asks who you are."
  }

  assert {
    condition     = endswith(azurerm_linux_web_app.this.auth_settings_v2[0].active_directory_v2[0].tenant_auth_endpoint, "/${var.tenant_id}/v2.0") && azurerm_linux_web_app.this.auth_settings_v2[0].active_directory_v2[0].allowed_applications == tolist([var.foundation.portal.client_id])
    error_message = "Only this company's directory, and only a token made for this portal."
  }

  assert {
    condition     = azurerm_linux_web_app.this.auth_settings_v2[0].active_directory_v2[0].client_secret_setting_name == "OVERRIDE_USE_MI_FIC_ASSERTION_CLIENTID" && azurerm_linux_web_app.this.app_settings["OVERRIDE_USE_MI_FIC_ASSERTION_CLIENTID"] == var.foundation.portal.identity_client_id
    error_message = "The sign-in is signed by the managed identity. If this is missing, App Service falls back to a weaker flow and says nothing."
  }

  assert {
    condition     = !azurerm_linux_web_app.this.ftp_publish_basic_authentication_enabled && !azurerm_linux_web_app.this.webdeploy_publish_basic_authentication_enabled && azurerm_linux_web_app.this.site_config[0].ftps_state == "Disabled" && azurerm_linux_web_app.this.site_config[0].scm_ip_restriction_default_action == "Deny" && azurerm_linux_web_app.this.https_only
    error_message = "No publishing passwords, no FTP, no open publishing site, no plain HTTP."
  }

  # --- The data ---

  assert {
    condition     = { for name, z in azurerm_private_dns_zone.this : name => z.name } == { vault = "privatelink.vaultcore.azure.net", blob = "privatelink.blob.core.windows.net" }
    error_message = "A wrong zone name gives no error: the portal just looks for its data on the Internet."
  }

  assert {
    condition     = { for name, d in azurerm_monitor_diagnostic_setting.this : name => join(" ", sort([for l in d.enabled_log : l.category])) } == { portal = "AppServiceAuditLogs AppServiceAuthenticationLogs AppServiceHTTPLogs", vault = "AuditEvent", files = "StorageDelete StorageRead StorageWrite" }
    error_message = "The portal, the vault and the files send their logs."
  }
}

run "the_first_outside_host_brings_the_firewall" {
  command = plan
  variables {
    allowed_hosts = ["api.supplier.example"]
  }

  assert {
    condition     = length(azurerm_firewall.this) == 1 && length(azurerm_route.through_the_firewall) == 1 && length(azurerm_subnet_route_table_association.app) == 1 && length(azurerm_network_security_rule.through_the_firewall) == 1
    error_message = "To call another company, there has to be a firewall in the way."
  }

  assert {
    condition     = one(azurerm_firewall.this).sku_tier == "Basic" && one(azurerm_route.through_the_firewall).address_prefix == "0.0.0.0/0" && one(azurerm_route.through_the_firewall).next_hop_type == "VirtualAppliance"
    error_message = "Everything that leaves goes through the firewall."
  }

  assert {
    condition     = toset(flatten([for c in one(azurerm_firewall_policy_rule_collection_group.names).application_rule_collection : [for r in c.rule : r.destination_fqdns] if c.action == "Allow"])) == toset(["api.supplier.example", "login.microsoftonline.com"])
    error_message = "The firewall allows Entra ID and the hosts in the list, by name."
  }

  assert {
    condition     = length(one(azurerm_firewall_policy_rule_collection_group.names).network_rule_collection) == 0
    error_message = "Network rules are read first: one of them would skip the names."
  }

  assert {
    condition     = [for c in one(azurerm_firewall_policy_rule_collection_group.names).application_rule_collection : c.action if c.priority == 65000 && c.rule[0].destination_fqdns == tolist(["*"])] == ["Deny"]
    error_message = "The last word of the firewall is no."
  }

  assert {
    condition     = contains(keys(azurerm_monitor_diagnostic_setting.this), "firewall")
    error_message = "A firewall that says no and tells nobody is half a firewall."
  }
}

run "a_wildcard_is_rejected" {
  command = plan
  variables {
    allowed_hosts = ["*.supplier.example"]
  }
  expect_failures = [var.allowed_hosts]
}
