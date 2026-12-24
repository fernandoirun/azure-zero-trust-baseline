# Where every log ends up. The rules that read them are in 2-security.

resource "azurerm_log_analytics_workspace" "security" {
  name                = "log-${var.company}-security"
  resource_group_name = azurerm_resource_group.this["security"].name
  location            = var.location
  sku                 = "PerGB2018"
  retention_in_days   = 90 # included in the price once Sentinel is on

  local_authentication_enabled = false # no workspace keys: only Entra ID

  # No daily cap: whoever wanted to blind us would only have to reach it. The budget below warns instead.
}

resource "azurerm_sentinel_log_analytics_workspace_onboarding" "this" {
  workspace_id = azurerm_log_analytics_workspace.security.id
}

resource "azurerm_monitor_aad_diagnostic_setting" "entra" {
  name                       = "to-sentinel"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.security.id

  dynamic "enabled_log" {
    for_each = toset(["AuditLogs", "ServicePrincipalSignInLogs", "SignInLogs"])
    content {
      category = enabled_log.value
    }
  }
}

resource "azurerm_monitor_diagnostic_setting" "azure" {
  name                       = "to-sentinel"
  target_resource_id         = local.subscription
  log_analytics_workspace_id = azurerm_log_analytics_workspace.security.id

  dynamic "enabled_log" {
    for_each = toset(["Administrative", "Policy", "Security"])
    content {
      category = enabled_log.value
    }
  }
}

# Who reads the state, which is reading the whole infrastructure.
resource "azurerm_monitor_diagnostic_setting" "state" {
  name                       = "to-sentinel"
  target_resource_id         = "${azurerm_storage_account.state.id}/blobServices/default"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.security.id

  dynamic "enabled_log" {
    for_each = toset(["StorageDelete", "StorageRead", "StorageWrite"])
    content {
      category = enabled_log.value
    }
  }
}

# --- Who gets an email -----------------------------------------------------------------

resource "azurerm_monitor_action_group" "security" {
  name                = "ag-${var.company}-security"
  resource_group_name = azurerm_resource_group.this["security"].name
  short_name          = "security"

  email_receiver {
    name          = "security-mailbox"
    email_address = var.security_email
  }
}

# Sentinel opens incidents and tells nobody. This reads the alerts themselves, so closing incidents does not
# mute it, and only an Owner can switch it off.
resource "azurerm_monitor_scheduled_query_rules_alert_v2" "bell" {
  for_each = {
    a-detection-fired = {
      query     = "SecurityAlert"
      every     = "PT5M"
      looks_at  = "PT10M" # twice the wait: better two emails than none
      once_only = false
    }
    # Entra ID's own export is outside the subscription, so nobody hears it being deleted. The silence, yes,
    # a day later. A quiet bank holiday can ring it too.
    entra-went-quiet = {
      query     = "AuditLogs | summarize Events = count() | where Events == 0 and toscalar(SigninLogs | count) == 0" # no union: Azure Monitor does not take it
      every     = "PT1H"
      looks_at  = "P1D"
      once_only = true
    }
  }

  name                    = each.key
  resource_group_name     = azurerm_resource_group.this["security"].name
  location                = var.location
  scopes                  = [azurerm_log_analytics_workspace.security.id]
  enabled                 = true
  severity                = 1
  evaluation_frequency    = each.value.every
  window_duration         = each.value.looks_at
  auto_mitigation_enabled = each.value.once_only
  skip_query_validation   = true # the tables appear with the first event

  criteria {
    query                   = each.value.query
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 0
  }

  action {
    action_groups = [azurerm_monitor_action_group.security.id]
  }
}

# The last resort: these do not go through the workspace. If somebody cuts the wire, the alert cannot travel
# along it. They also ring when a pipeline changes one of these things, which is the point.
resource "azurerm_monitor_activity_log_alert" "last_resort" {
  for_each = {
    log-export-deleted    = "Microsoft.Insights/diagnosticSettings/delete"
    log-export-changed    = "Microsoft.Insights/diagnosticSettings/write"
    workspace-deleted     = "Microsoft.OperationalInsights/workspaces/delete"
    sentinel-disconnected = "Microsoft.SecurityInsights/onboardingStates/delete"
    detection-deleted     = "Microsoft.SecurityInsights/alertRules/delete"
    detection-changed     = "Microsoft.SecurityInsights/alertRules/write"
    incidents-muted       = "Microsoft.SecurityInsights/automationRules/write"
    bell-deleted          = "Microsoft.Insights/scheduledQueryRules/delete"
    bell-changed          = "Microsoft.Insights/scheduledQueryRules/write"
    bell-switched-off     = "Microsoft.Insights/scheduledQueryRules/disable/action" # Azure does it by itself if the query fails for a week
    last-resort-deleted   = "Microsoft.Insights/activityLogAlerts/delete"
  }

  name                = each.key
  resource_group_name = azurerm_resource_group.this["security"].name
  location            = "global"
  scopes              = [local.subscription]
  enabled             = true

  criteria {
    category       = "Administrative"
    operation_name = each.value
    status         = "Succeeded"
  }

  action {
    action_group_id = azurerm_monitor_action_group.security.id
  }
}

resource "azurerm_consumption_budget_subscription" "this" {
  name            = "budget-${var.company}"
  subscription_id = local.subscription
  amount          = var.monthly_budget
  time_grain      = "Monthly"

  time_period {
    start_date = formatdate("YYYY-MM-01'T'00:00:00Z", plantimestamp()) # Azure refuses a month that is over
  }

  dynamic "notification" {
    for_each = toset(["80", "100"])
    content {
      threshold      = tonumber(notification.value)
      operator       = "GreaterThanOrEqualTo"
      threshold_type = "Forecasted"
      contact_emails = [var.security_email]
    }
  }

  lifecycle {
    ignore_changes = [time_period] # or it would be replaced every month
  }
}
