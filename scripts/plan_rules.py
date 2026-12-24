"""Rules over EVERY resource in the plan, including the ones no test knows about.

    python scripts/plan_rules.py 3-portal

A test looks at what somebody remembered to test. This looks at everything, and a kind of
resource that nobody has judged yet is a failure too: first decide what is dangerous about it.
"""

import json
import re
import sys
from collections.abc import Iterator

from plan import plans

EMERGENCY_GROUP = "00000000-0000-0000-0000-0000000000ee"  # the ID it has in tests/plan.tftest.hcl
GLOBAL_ADMINISTRATOR = "62e90394-69f5-4237-9190-012177145e10"

# What each PIM group may hold, by the ID it has in tests/plan.tftest.hcl. The names are Azure's roles, the IDs Entra ID's.
TIERS = {
    "00000000-0000-0000-0000-0000000000f0": {
        "Owner", "Storage Blob Data Contributor", GLOBAL_ADMINISTRATOR,
    },
    "00000000-0000-0000-0000-0000000000f1": {"Contributor", "Microsoft Sentinel Responder"},
    "00000000-0000-0000-0000-0000000000f2": {"729827e3-9c14-49f7-bb1b-9608f156bbb8"},  # Helpdesk Administrator
}  # fmt: skip
# Access that never expires, one line per case. Everybody else goes through PIM.
STANDING_ROLES = {
    "azurerm_role_assignment.pipeline": {"Contributor", "Managed Identity Operator", "Microsoft Sentinel Contributor"},
    "azurerm_role_assignment.pipeline_state": {"Storage Blob Data Contributor"},
    "azurerm_role_assignment.portal_data": {"Key Vault Secrets User", "Storage Blob Data Contributor"},
    "azurerm_role_assignment.portal_sends_logs": {None},  # our own role, judged below
}
# Microsoft Graph permissions somebody has reviewed. RoleManagement.*, AppRoleAssignment.* or
# Application.ReadWrite.* would let a pipeline make itself Global Administrator.
GRAPH_PERMISSIONS = {
    "00000000-0000-0000-0000-000000000000",  # default access to the portal
    "7ab1d382-f21e-4acd-a863-ba3e13f7da61",  # Directory.Read.All
    "246dd0d5-5bd0-4def-940b-0421030a5b68",  # Policy.Read.All
    "01c0a623-fc9b-48e9-b794-0756f8e8f067",  # Policy.ReadWrite.ConditionalAccess
}
# The only blocks that hand out power. A new one is a failure, however normal it looks.
# Who gets what in each of them is in tests/wiring.tftest.hcl.
POWER = {
    *STANDING_ROLES, "azurerm_role_assignment.tier", "azuread_directory_role_assignment.tier",
    "azuread_privileged_access_group_eligibility_schedule.admin",
    "azuread_app_role_assignment.pipeline", "azuread_app_role_assignment.portal_users",
    "azuread_application_federated_identity_credential.pipeline", "azuread_application_federated_identity_credential.portal",
}  # fmt: skip
LOG_SENDER = {"Microsoft.OperationalInsights/workspaces/read", "Microsoft.OperationalInsights/workspaces/sharedKeys/action"}
SUBSCRIPTION = "/subscriptions/00000000-0000-0000-0000-000000000001"
SECURITY_GROUP = SUBSCRIPTION + "/resourceGroups/rg-lumen-security"
WORKSPACE = SECURITY_GROUP + "/providers/Microsoft.OperationalInsights/workspaces/log-lumen-security"
MAILBOX = "security@lumenelectrical.example"
PORTAL = "00000000-0000-0000-0000-0000000000d2"  # the application people sign in with
# Entra ID's own names for "any MFA" and "one that a fake page cannot steal".
MFA = {f"/policies/authenticationStrengthPolicies/00000000-0000-0000-0000-00000000000{n}" for n in (2, 4)}
PUBLIC_ON_PURPOSE = {"azurerm_storage_account.state", "azurerm_linux_web_app.this"}
PORTAL_SETTINGS = {"AZURE_CLIENT_ID", "OVERRIDE_USE_MI_FIC_ASSERTION_CLIENTID", "KEY_VAULT_URI", "BLOB_ENDPOINT"}
GITHUB_SUBJECT = re.compile(r"repo:[^/:*]+@\d+/[^/:*]+@\d+:environment:[a-z]+:ref:refs/heads/main")

NOTHING_TO_JUDGE = {
    "azurerm_consumption_budget_subscription", "azurerm_private_dns_zone", "azurerm_private_dns_zone_virtual_network_link",
    "azurerm_resource_group", "azurerm_route_table", "azurerm_sentinel_log_analytics_workspace_onboarding",
    "azurerm_service_plan", "azurerm_subnet_network_security_group_association",
    "azurerm_subnet_route_table_association", "azurerm_user_assigned_identity", "azuread_service_principal",
}  # fmt: skip

Resource = dict


def wrong(resource: Resource, **expected: object) -> Iterator[str]:
    """Say which attributes are not exactly what they should be. Not written, or not known yet, is wrong too."""
    for path, value in expected.items():
        found = resource["after"]
        for step in path.split("__"):
            found = found[0] if isinstance(found, list) and found else found
            found = found.get(step) if isinstance(found, dict) else None
        if found != value:
            yield f"{path.replace('__', '.')} is {found!r} and should be {value!r}"


def role_assignment(r: Resource) -> Iterator[str]:
    role, block = r["after"].get("role_definition_name"), r["address"].split("[")[0]
    tier = TIERS.get(r["after"].get("principal_id"))
    if tier is not None and role not in tier:
        yield f"role {role!r} does not belong to this tier"
    if tier is None and role not in STANDING_ROLES.get(block, set()):
        yield f"role {role!r} forever; use PIM or write down why not"


def directory_role(r: Resource) -> Iterator[str]:
    tier = TIERS.get(r["after"].get("principal_object_id"))
    if tier is None:
        yield "Entra ID role given to somebody who is not a PIM group"
    elif r["after"].get("role_id") not in tier:
        yield "Entra ID role that does not belong to this tier"


def custom_role(r: Resource) -> Iterator[str]:
    for action in [a for p in r["after"]["permissions"] for a in (p["actions"] or []) + (p["data_actions"] or [])]:
        if action not in LOG_SENDER:
            yield f"custom role with {action}"


def graph_permission(r: Resource) -> Iterator[str]:
    if r["after"].get("app_role_id") not in GRAPH_PERMISSIONS:
        yield "permission in Microsoft Graph that nobody has reviewed"


def consent(r: Resource) -> Iterator[str]:
    if extra := set(r["after"]["claim_values"]) - {"openid", "profile", "email"}:
        yield f"asks for more than who is signing in: {', '.join(sorted(extra))}"


def federated_credential(r: Resource) -> Iterator[str]:
    yield from wrong(r, audiences=["api://AzureADTokenExchange"])
    issuer, subject = r["after"].get("issuer") or "", r["after"].get("subject") or ""
    if issuer.startswith("https://login.microsoftonline.com/"):
        return  # the portal's managed identity
    if issuer != "https://token.actions.githubusercontent.com":
        yield f"trusts tokens from {issuer!r}"
    if not GITHUB_SUBJECT.fullmatch(subject):
        yield f"{subject!r} is not one environment and the main branch of one repository with its permanent IDs"


def group(r: Resource) -> Iterator[str]:
    yield from wrong(r, assignable_to_role=True)
    if not r["after"].get("owners"):
        yield "no owner written, so it will be whoever runs Terraform, for good"


def group_rules(r: Resource) -> Iterator[str]:
    for asked_or_given in "activation_rules", "active_assignment_rules":
        reason_and_mfa = {f"{asked_or_given}__require_{what}": True for what in ("justification", "multifactor_authentication")}
        yield from wrong(r, **reason_and_mfa)
    yield from wrong(r, active_assignment_rules__expiration_required=True,
                     notification_rules__eligible_activations__admin_notifications__additional_recipients=[MAILBOX])  # fmt: skip
    if r["after"]["activation_rules"][0].get("maximum_duration") not in {"PT1H", "PT4H", "PT8H"}:
        yield "an activation lasts more than a working day"


def conditional_access(r: Resource) -> Iterator[str]:
    yield from wrong(r, conditions__users__excluded_groups=[EMERGENCY_GROUP], conditions__users__excluded_users=None,
                     conditions__users__excluded_roles=None, conditions__applications__excluded_applications=None)  # fmt: skip
    conditions = r["after"]["conditions"][0]
    guests = conditions["users"][0]["excluded_guests_or_external_users"]
    if guests and not conditions["applications"][0]["included_user_actions"]:
        yield "leaves guests out"
    if conditions["locations"] or conditions["platforms"] or conditions["devices"]:
        yield "only applies in some places or on some devices"
    grant = r["after"]["grant_controls"][0]
    asks_for_mfa = grant["authentication_strength_policy_id"] in MFA and not grant["built_in_controls"]
    if grant["built_in_controls"] != ["block"] and not asks_for_mfa:
        yield "neither blocks nor asks for MFA"
    if (roles := conditions["users"][0]["included_roles"]) and GLOBAL_ADMINISTRATOR not in roles:
        yield "is for administrators and leaves out the biggest one"
    if r["after"]["state"] == "enabled":
        yield "is on from the first day"
    if r["after"]["state"] == "disabled" and not conditions["applications"][0]["included_user_actions"]:
        yield "is off, when it could be reporting"


def public_ip(r: Resource) -> Iterator[str]:
    if not r["address"].startswith("azurerm_public_ip.firewall["):
        yield "public IP address"


def network_rule(r: Resource) -> Iterator[str]:
    rule = r["after"]
    if rule["access"] != "Allow":
        return
    yield from wrong(r, protocol="Tcp", destination_port_range="443")
    ends = {rule.get("source_address_prefix"), rule.get("destination_address_prefix")}
    if rule["direction"] == "Outbound" and "azurerm_firewall.this[0]" in r["plan"]:
        ends -= {"Internet"}  # the route sends it to the firewall, which decides by name
    if not all(end == "AzureActiveDirectory" or re.fullmatch(r"10\.40\.\d+\.\d+/2\d", end or "") for end in ends):
        yield f"allows {rule.get('source_address_prefix')} > {rule.get('destination_address_prefix')}"


def network_group(r: Resource) -> Iterator[str]:
    if r["after"].get("security_rule"):
        yield "rules written inside the group are not judged; write each one as its own resource"


def network(r: Resource) -> Iterator[str]:
    yield from wrong(r, dns_servers=None)  # not written is Azure's own DNS, which knows the private names


def private_endpoint(r: Resource) -> Iterator[str]:
    if r["after"]["private_service_connection"][0].get("private_connection_resource_id"):
        yield "leads to something that is not in this plan"  # the ID of ours is not known yet


def subnet(r: Resource) -> Iterator[str]:
    yield from wrong(r, default_outbound_access_enabled=False)


def firewall_rules(r: Resource) -> Iterator[str]:
    if r["after"].get("network_rule_collection") or r["after"].get("nat_rule_collection"):
        yield "network and NAT rules skip the list of names"
    for collection in r["after"]["application_rule_collection"]:
        for rule in collection["rule"]:
            if collection["action"] != "Allow":
                continue
            if any("*" in host for host in rule["destination_fqdns"] or ["*"]) or rule["web_categories"]:
                yield "allows a whole family of hosts"
            if [p["type"] for p in rule["protocols"]] != ["Https"]:
                yield "allows something that is not HTTPS"


def firewall(r: Resource) -> Iterator[str]:
    yield from wrong(r, sku_name="AZFW_VNet")
    if not (r["after"].get("firewall_policy_id") or r["unknown"].get("firewall_policy_id")):
        yield "does not read the list of names"


def firewall_policy(r: Resource) -> Iterator[str]:
    yield from wrong(r, threat_intelligence_mode="Alert")


def route(r: Resource) -> Iterator[str]:
    yield from wrong(r, address_prefix="0.0.0.0/0", next_hop_type="VirtualAppliance")


def storage(r: Resource) -> Iterator[str]:
    yield from wrong(r, shared_access_key_enabled=False, allow_nested_items_to_be_public=False,
                     local_user_enabled=False, min_tls_version="TLS1_2", blob_properties__versioning_enabled=True)  # fmt: skip
    if r["address"] not in PUBLIC_ON_PURPOSE:
        yield from wrong(r, network_rules__default_action="Deny", network_rules__bypass=["None"],
                         allowed_copy_scope="PrivateLink")  # fmt: skip


def container(r: Resource) -> Iterator[str]:
    if r["after"].get("container_access_type") not in (None, "private"):
        yield "anonymous access"


def vault(r: Resource) -> Iterator[str]:
    yield from wrong(r, rbac_authorization_enabled=True, purge_protection_enabled=True,
                     network_acls__default_action="Deny", network_acls__bypass="None")  # fmt: skip


def web_app(r: Resource) -> Iterator[str]:
    yield from wrong(r, https_only=True, auth_settings_v2__require_authentication=True, auth_settings_v2__auth_enabled=True,
                     ftp_publish_basic_authentication_enabled=False, webdeploy_publish_basic_authentication_enabled=False,
                     site_config__scm_ip_restriction_default_action="Deny", site_config__vnet_route_all_enabled=True,
                     site_config__minimum_tls_version="1.2", site_config__remote_debugging_enabled=None, site_config__cors=[],
                     auth_settings_v2__require_https=True, auth_settings_v2__active_directory_v2__client_id=PORTAL,
                     auth_settings_v2__login__token_store_enabled=False,
                     auth_settings_v2__login__allowed_external_redirect_urls=None)  # fmt: skip
    settings = r["after"]["app_settings"].keys() | (r["unknown"].get("app_settings") or {}).keys()  # a key is not known yet
    if settings - PORTAL_SETTINGS or r["after"]["connection_string"] or r["after"]["storage_account"]:
        yield "a setting nobody has reviewed: if it is a password, it goes in the vault"


def workspace(r: Resource) -> Iterator[str]:
    yield from wrong(r, local_authentication_enabled=False, daily_quota_gb=None)  # a cap goes blind when somebody fills it
    if r["after"].get("retention_in_days", 0) < 90:
        yield "keeps the logs for less than 90 days"


def logs(r: Resource) -> Iterator[str]:
    if not r["after"].get("enabled_log"):
        yield "sends no logs"
    if r["after"].get("target_resource_id") not in (None, SUBSCRIPTION):  # None is ours, not known yet
        yield "reads the logs of something that is not in this plan"


def mailbox(r: Resource) -> Iterator[str]:
    yield from wrong(r, email_receiver__email_address=MAILBOX)


def alert(r: Resource) -> Iterator[str]:
    yield from wrong(r, enabled=True)
    if not r["after"].get("action"):
        yield "goes off and tells nobody"


def activity_alert(r: Resource) -> Iterator[str]:
    yield from alert(r)
    yield from wrong(r, scopes=[SUBSCRIPTION], criteria__status="Succeeded")


def detection(r: Resource) -> Iterator[str]:
    # None is "not written": the provider's own value, which is one result is enough and never keep quiet.
    yield from wrong(r, enabled=True, log_analytics_workspace_id=WORKSPACE, incident__create_incident_enabled=True,
                     suppression_enabled=None, trigger_operator=None, trigger_threshold=None,
                     query_frequency="PT5M", query_period="PT2H", event_grouping__aggregation_method="AlertPerResult",
                     alert_details_override__severity_column_name="AlertSeverity")  # fmt: skip
    if not r["after"].get("entity_mapping"):
        yield "does not say who or from where"


def exemption(r: Resource) -> Iterator[str]:
    if r["address"] != "azurerm_resource_policy_exemption.state" or not r["after"].get("expires_on"):
        yield "exemption nobody has reviewed, or with no end date"


def application(r: Resource) -> Iterator[str]:
    yield from wrong(r, sign_in_audience="AzureADMyOrg")
    if r["after"].get("password"):
        yield "has a password"
    for uri in [uri for web in r["after"]["web"] for uri in web["redirect_uris"] or []]:
        if not re.fullmatch(r"https://app-lumen-portal-\w+\.azurewebsites\.net/\.auth/login/aad/callback", uri):
            yield f"sends whoever signs in to {uri}"


def eligibility(r: Resource) -> Iterator[str]:
    yield from wrong(r, assignment_type="member")


def guardrail(r: Resource) -> Iterator[str]:
    yield from wrong(r, subscription_id=SUBSCRIPTION)
    regions = json.loads(r["after"].get("parameters") or "{}").get("listOfAllowedLocations")
    if regions and regions["value"] != ["francecentral"]:
        yield f"lets resources live in {', '.join(regions['value'])}"
    if r["after"].get("not_scopes"):
        yield "leaves part of the subscription out"


RULES = {
    "azuread_app_role_assignment": graph_permission,
    "azuread_application": application,
    "azuread_application_federated_identity_credential": federated_credential,
    "azuread_conditional_access_policy": conditional_access,
    "azuread_directory_role_assignment": directory_role,
    "azuread_group": group,
    "azuread_group_role_management_policy": group_rules,
    "azuread_group_without_members": group,
    "azuread_service_principal_delegated_permission_grant": consent,
    "azuread_privileged_access_group_eligibility_schedule": eligibility,
    "azurerm_firewall": firewall,
    "azurerm_firewall_policy": firewall_policy,
    "azurerm_firewall_policy_rule_collection_group": firewall_rules,
    "azurerm_key_vault": vault,
    "azurerm_linux_web_app": web_app,
    "azurerm_log_analytics_workspace": workspace,
    "azurerm_monitor_aad_diagnostic_setting": logs,
    "azurerm_monitor_action_group": mailbox,
    "azurerm_monitor_activity_log_alert": activity_alert,
    "azurerm_monitor_diagnostic_setting": logs,
    "azurerm_monitor_scheduled_query_rules_alert_v2": alert,
    "azurerm_network_security_group": network_group,
    "azurerm_network_security_rule": network_rule,
    "azurerm_private_endpoint": private_endpoint,
    "azurerm_public_ip": public_ip,
    "azurerm_resource_policy_exemption": exemption,
    "azurerm_role_assignment": role_assignment,
    "azurerm_role_definition": custom_role,
    "azurerm_route": route,
    "azurerm_sentinel_alert_rule_scheduled": detection,
    "azurerm_storage_account": storage,
    "azurerm_storage_container": container,
    "azurerm_subnet": subnet,
    "azurerm_subscription_policy_assignment": guardrail,
    "azurerm_virtual_network": network,
}


def problems(r: Resource) -> Iterator[str]:
    if r["address"].split("[")[0] not in POWER and r["type"] in {block.split(".")[0] for block in POWER}:
        yield "hands out power, and nobody has reviewed this block"
    if r["type"] in RULES:
        yield from RULES[r["type"]](r)
    elif r["type"] not in NOTHING_TO_JUDGE:
        yield "new kind of resource; decide what is dangerous about it and add it to scripts/plan_rules.py"

    # azurerm 5 spells it in two ways, and forgetting it means "open".
    can_be_public = (r["after"].keys() | r["unknown"].keys()) & {"public_network_access", "public_network_access_enabled"}
    closed = r["after"].get("public_network_access_enabled") is False or r["after"].get("public_network_access") == "Disabled"
    if can_be_public and not closed and r["address"] not in PUBLIC_ON_PURPOSE:
        yield "can be reached from the Internet"


def main() -> None:
    layer, judged = sys.argv[1], 0
    built = plans(layer)
    # In 3-portal there are two networks to judge: without the firewall and with it.
    runs = ["whole_plan"] + (["the_first_outside_host_brings_the_firewall"] if layer == "3-portal" else [])
    found = [f"FAIL {layer}: no plan called {run}; run `terraform test` to see why" for run in runs if run not in built]
    for run in [run for run in runs if run in built]:
        changes = [c for c in built[run]["resource_changes"] if c["mode"] == "managed"]
        addresses = {c["address"] for c in changes}
        for c in changes:
            r = {"type": c["type"], "address": c["address"], "plan": addresses,
                 "after": c["change"]["after"] or {}, "unknown": c["change"]["after_unknown"] or {}}  # fmt: skip
            found += [f"FAIL {r['address']}: {why}" for why in problems(r)]
            judged += 1
    print("\n".join([*dict.fromkeys(found), f"{layer}: {judged} resources judged, {len(set(found))} problems"]))
    sys.exit(bool(found))


if __name__ == "__main__":
    main()
