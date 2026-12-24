# Layer 3. Its own pipeline runs this: the portal, its data and its network.
# It owns one resource group. It cannot give out roles, change a guardrail or touch the logs already sent.

terraform {
  required_version = "~> 1.17"

  # The account name comes from the command line: -backend-config="storage_account_name=..."
  backend "azurerm" {
    container_name   = "portal"
    key              = "terraform.tfstate"
    use_azuread_auth = true
    use_oidc         = true
  }

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.16"
    }
  }
}

provider "azurerm" {
  subscription_id     = var.subscription_id
  storage_use_azuread = true

  features {
    key_vault {
      purge_soft_delete_on_destroy = false # purge protection would refuse anyway
    }
    storage {
      data_plane_available = false # the data is on the private network, and GitHub is not
    }
  }
}
