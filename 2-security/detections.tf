# One folder per detection in /detections. Terraform deploys the same query.kql that the tests run.

locals {
  folder     = "${path.module}/../detections"
  detections = { for f in fileset(local.folder, "*/rule.json") : dirname(f) => jsondecode(file("${local.folder}/${f}")) }

  # The IDs the queries compare against.
  values = {
    emergency_account_ids = jsonencode(sort(data.azuread_group.emergency.members))
    privileged_group_ids  = jsonencode(sort(concat(var.foundation.privileged_group_ids, [var.emergency_group_id])))
    pim_principal_id      = data.azuread_service_principal.pim.object_id
    pipeline_client_ids   = jsonencode(sort([for p in var.foundation.pipelines : p.client_id])) # Azure's log does not use the object ID
  }
}

# Microsoft's PIM service. The client ID is the same in every tenant, the object ID is not.
data "azuread_service_principal" "pim" {
  client_id = "01fc33a7-78ba-4d2f-a4b7-768e336e890e"
}

resource "azurerm_sentinel_alert_rule_scheduled" "this" {
  for_each = local.detections

  name                       = each.key
  display_name               = each.value.name
  description                = "${each.value.what_to_do} ATT&CK: ${join(", ", each.value.attack)}."
  log_analytics_workspace_id = var.foundation.workspace_id
  enabled                    = true
  severity                   = each.value.severity
  tactics                    = each.value.tactics
  techniques                 = each.value.techniques
  query                      = templatefile("${local.folder}/${each.key}/query.kql", local.values)

  # Every five minutes, whatever arrived in the last five, even if it happened up to two hours ago.
  query_frequency = "PT5M"
  query_period    = "PT2H"

  event_grouping {
    aggregation_method = "AlertPerResult"
  }

  incident {
    create_incident_enabled = true
    grouping {
      enabled                = true
      entity_matching_method = "Selected"
      by_entities            = ["Account", "IP"] # one incident per person, not one per resource they touched
      lookback_duration      = "PT5H"
    }
  }

  alert_details_override {
    severity_column_name = "AlertSeverity"
  }

  dynamic "entity_mapping" {
    for_each = each.value.entities
    content {
      entity_type = entity_mapping.value.type
      field_mapping {
        identifier  = entity_mapping.value.identifier
        column_name = entity_mapping.value.column
      }
    }
  }
}
