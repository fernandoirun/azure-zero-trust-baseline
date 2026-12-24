# Layer 1. A person runs this, with a second person looking. No pipeline can.
# Everything that hands out permissions lives here.

terraform {
  required_version = "~> 1.17"

  # The first run creates this very account, so it starts with a local state. docs/rollout.md says how it moves here.
  backend "azurerm" {
    container_name   = "foundation"
    key              = "terraform.tfstate"
    use_azuread_auth = true
  }

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
  }
}

provider "azurerm" {
  subscription_id     = var.subscription_id
  storage_use_azuread = true # account keys are switched off, so Terraform signs in too

  # The pipelines own one resource group each and cannot register these themselves.
  resource_providers_to_register = [
    "Microsoft.Consumption",
    "Microsoft.Insights",
    "Microsoft.KeyVault",
    "Microsoft.ManagedIdentity",
    "Microsoft.Network",
    "Microsoft.OperationalInsights",
    "Microsoft.OperationsManagement",
    "Microsoft.PolicyInsights",
    "Microsoft.SecurityInsights",
    "Microsoft.Storage",
    "Microsoft.Web",
  ]

  features {}
}

# Entra ID does not let the Azure CLI touch PIM for Groups, whoever signs in (azure-cli#22775). So this half
# signs in as an application with a certificate, created for the occasion and deleted when it ends.
provider "azuread" {
  tenant_id               = var.tenant_id
  use_cli                 = false
  client_id               = var.setup_app.client_id
  client_certificate_path = var.setup_app.certificate_path
}
