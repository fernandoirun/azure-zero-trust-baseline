# Made-up answers for Entra ID. The permission IDs are Microsoft Graph's real ones.

mock_resource "azuread_application" {
  defaults = {
    id        = "/applications/00000000-0000-0000-0000-0000000000d1"
    client_id = "00000000-0000-0000-0000-0000000000d2"
  }
}

mock_data "azuread_service_principal" {
  defaults = {
    object_id = "00000000-0000-0000-0000-0000000000d4"
    app_role_ids = {
      "Directory.Read.All"                 = "7ab1d382-f21e-4acd-a863-ba3e13f7da61"
      "Policy.Read.All"                    = "246dd0d5-5bd0-4def-940b-0421030a5b68"
      "Policy.ReadWrite.ConditionalAccess" = "01c0a623-fc9b-48e9-b794-0756f8e8f067"
    }
  }
}

mock_data "azuread_group" {
  defaults = {
    members                 = ["00000000-0000-0000-0000-0000000000e1", "00000000-0000-0000-0000-0000000000e2"]
    assignable_to_role      = true
    onpremises_sync_enabled = false
    dynamic_membership      = []
  }
}

mock_data "azuread_user" {
  defaults = {
    account_enabled         = true
    onpremises_sync_enabled = false
    user_principal_name     = "emergency@contoso.onmicrosoft.com"
  }
}
