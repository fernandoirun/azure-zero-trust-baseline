# The two identities GitHub Actions deploys with. No password: GitHub signs a token that says which
# environment and which branch of this repository the job runs in, and Entra ID checks the signature.

locals {
  github_repo = "repo:${var.github.owner}@${var.github.owner_id}/${var.github.repo}@${var.github.repo_id}"

  pipelines = {
    # Tier 0, even if it cannot make anybody an administrator: it can switch Conditional Access off.
    security = {
      graph = ["Directory.Read.All", "Policy.Read.All", "Policy.ReadWrite.ConditionalAccess"]
      azure = {
        "Microsoft Sentinel Contributor" = azurerm_resource_group.this["security"].id
      }
    }
    # No role over the data, but it can run code as the portal: whoever controls it reads what the portal reads.
    portal = {
      graph = []
      azure = {
        "Contributor"               = azurerm_resource_group.this["portal"].id
        "Managed Identity Operator" = azurerm_user_assigned_identity.portal.id
      }
    }
  }

  graph_grants = merge([for name, p in local.pipelines : { for role in p.graph : "${name}/${role}" => { pipeline = name, role = role } }]...)
  azure_grants = merge([for name, p in local.pipelines : { for role, scope in p.azure : "${name}/${role}" => { pipeline = name, role = role, scope = scope } }]...)
}

resource "azuread_application" "pipeline" {
  for_each = local.pipelines

  display_name     = "github-${var.company}-${each.key}"
  sign_in_audience = "AzureADMyOrg"
}

resource "azuread_service_principal" "pipeline" {
  for_each = local.pipelines

  client_id = azuread_application.pipeline[each.key].client_id
}

resource "azuread_application_federated_identity_credential" "pipeline" {
  for_each = local.pipelines

  application_id = azuread_application.pipeline[each.key].id
  display_name   = "github-environment-${each.key}"
  issuer         = "https://token.actions.githubusercontent.com"
  audiences      = ["api://AzureADTokenExchange"]

  # GitHub leaves the branch out unless the repository asks for it (docs/rollout.md has the command). Until
  # then no token matches. Without the branch, a job on any branch could say "environment: security" and get in.
  subject = "${local.github_repo}:environment:${each.key}:ref:refs/heads/main"
}

data "azuread_service_principal" "graph" {
  client_id = "00000003-0000-0000-c000-000000000000" # Microsoft Graph, the same in every tenant
}

resource "azuread_app_role_assignment" "pipeline" {
  for_each = local.graph_grants

  app_role_id         = data.azuread_service_principal.graph.app_role_ids[each.value.role]
  principal_object_id = azuread_service_principal.pipeline[each.value.pipeline].object_id
  resource_object_id  = data.azuread_service_principal.graph.object_id
}

resource "azurerm_role_assignment" "pipeline" {
  for_each = local.azure_grants

  scope                = each.value.scope
  role_definition_name = each.value.role
  principal_id         = azuread_service_principal.pipeline[each.value.pipeline].object_id
  principal_type       = "ServicePrincipal"
}

# Each one reads and writes its own state, never the state of the layer above.
resource "azurerm_role_assignment" "pipeline_state" {
  for_each = local.pipelines

  scope                = azurerm_storage_container.state[each.key].id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azuread_service_principal.pipeline[each.key].object_id
  principal_type       = "ServicePrincipal"
}

# The portal has to send its logs to the workspace. This is the least that allows it: no reading, no deleting.
resource "azurerm_role_definition" "log_sender" {
  name        = "Log sender (${var.company})"
  description = "Choose this workspace as the destination of a diagnostic setting."
  scope       = azurerm_resource_group.this["security"].id

  permissions {
    actions = [
      "Microsoft.OperationalInsights/workspaces/read",
      "Microsoft.OperationalInsights/workspaces/sharedKeys/action",
    ]
  }
}

resource "azurerm_role_assignment" "portal_sends_logs" {
  scope              = azurerm_log_analytics_workspace.security.id
  role_definition_id = azurerm_role_definition.log_sender.role_definition_resource_id
  principal_id       = azuread_service_principal.pipeline["portal"].object_id
  principal_type     = "ServicePrincipal"
}
