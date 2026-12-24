plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "azurerm" {
  enabled = true
  version = "0.33.0"
  source  = "github.com/terraform-linters/tflint-ruleset-azurerm"
}

# This is a reference to deploy, look at and take down. In a real company, turn it on.
rule "azurerm_resources_missing_prevent_destroy" {
  enabled = false
}

# Auto heal needs to know how the application fails, and there is no application here.
rule "azurerm_app_service_missing_auto_heal_setting" {
  enabled = false
}
