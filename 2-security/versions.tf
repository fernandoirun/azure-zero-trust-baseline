# Layer 2. Its own pipeline runs this: who gets in, and what wakes us up.
# It can weaken the sign-in rules, so it counts as tier 0. It cannot make anybody an administrator.

terraform {
  required_version = "~> 1.17"

  # The account name comes from the command line: -backend-config="storage_account_name=..."
  backend "azurerm" {
    container_name   = "security"
    key              = "terraform.tfstate"
    use_azuread_auth = true
    use_oidc         = true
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
  subscription_id = var.subscription_id
  features {}
}

provider "azuread" {
  tenant_id = var.tenant_id
}
