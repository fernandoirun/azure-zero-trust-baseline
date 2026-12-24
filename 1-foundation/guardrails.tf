# Azure Policy: rules that also stop what is done by hand in the portal, and what the pipelines do.
# They are assigned here so that no pipeline can remove the rule that is in its way.
#
# scripts/check_policies.py compares every definition below with the ones Microsoft publishes.

locals {
  regions = [var.location]

  guardrails = {
    allowed-regions = {
      source     = "General/AllowedLocations_Deny.json"
      definition = "e56962a6-4747-49cd-b67b-bf8b01975c4c"
      parameters = { listOfAllowedLocations = local.regions, effect = "Deny" }
      why        = "Data stays in the region we chose."
    }
    allowed-regions-for-groups = {
      source     = "General/ResourceGroupAllowedLocations_Deny.json"
      definition = "e765b5de-1225-4ba3-bd56-1ac6695af988"
      parameters = { listOfAllowedLocations = local.regions, effect = "Deny" }
      why        = "The previous one does not look at resource groups."
    }
    no-public-ip-on-machines = {
      source     = "Network/NetworkPublicIPNic_Deny.json"
      definition = "83a86a26-fd1f-447c-b59d-e51f44264114"
      parameters = {} # it has no effect parameter: it always denies, so "enforce" is the only switch
      why        = "No network card gets a public address of its own."
    }
    storage-private = {
      source     = "Storage/StoragePublicNetworkAccess_AuditDeny.json"
      definition = "b2982f36-99f2-4db5-8eff-283140c09693"
      parameters = { effect = "Deny" }
      why        = "Data is reached through the private network."
    }
    storage-no-keys = {
      source     = "Storage/StorageAccountAllowSharedKeyAccess_Audit.json"
      definition = "8c6a50c6-9ffd-4ae7-986f-5fa6111f9a54"
      parameters = { effect = "Deny" }
      why        = "No shared keys: every access has a name."
    }
    storage-no-anonymous = {
      source     = "Storage/ASC_Storage_DisallowPublicBlobAccess_Audit.json"
      definition = "4fa4b6c0-31ca-4c0d-b10d-24b96f62a751"
      parameters = { effect = "Deny" }
      why        = "It also covers the state account, which is exempt from storage-private."
    }
    vault-private = {
      source     = "Key Vault/PublicNetworkAccess_Audit.json"
      definition = "405c5871-3e91-4644-8a63-58e19d68ff5b"
      parameters = { effect = "Deny" }
      why        = "Same as storage, for secrets."
    }
    vault-logs = {
      source     = "Monitoring/DiagnosticSettingsExistsAudit_Audit.json"
      definition = "187242f4-89c6-4c43-9a4e-188c0efacc5f"
      parameters = {
        effect           = "AuditIfNotExists" # the strongest it has: it reports
        requiredLogLevel = "Audit"
        resourceTypeList = ["microsoft.keyvault/vaults"]
      }
      why = "A vault without logs is a blind spot."
    }
  }
}

resource "azurerm_subscription_policy_assignment" "guardrail" {
  for_each = local.guardrails

  name                 = each.key
  display_name         = "Guardrail: ${each.key}"
  description          = each.value.why
  subscription_id      = local.subscription
  policy_definition_id = "/providers/Microsoft.Authorization/policyDefinitions/${each.value.definition}"
  parameters           = length(each.value.parameters) == 0 ? null : jsonencode({ for name, value in each.value.parameters : name => { value = value } })

  # Off means "report it". That is how every one of them starts.
  enforce = contains(var.enforced_guardrails, each.key)

  non_compliance_message {
    content = "Guardrail ${each.key}: ${each.value.why}"
  }
}

# The one place where we skip our own rule, written down and with an end date.
resource "azurerm_resource_policy_exemption" "state" {
  name                 = "state-account-public-endpoint"
  resource_id          = azurerm_storage_account.state.id
  policy_assignment_id = azurerm_subscription_policy_assignment.guardrail["storage-private"].id
  exemption_category   = "Waiver"
  description          = "GitHub's standard runners cannot reach a private network. Meanwhile: no keys, no anonymous access, one role per container."
  expires_on           = "2027-12-31T00:00:00Z"
}
