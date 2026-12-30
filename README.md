**[Leer en español](README.es.md)**

# azure-zero-trust-baseline

[![ci](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml/badge.svg)](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml)

This is Terraform for the Azure of a company of 25 people, and the idea is that whoever steals a password doesn't get very far with it. Being on the office network doesn't open anything, everybody signs in with MFA, and administrators ask for the role and lose it a few hours later. The company, Lumen Electrical, is invented and I've never applied this to a real tenant.

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/access-en-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/access-en-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/access-en-light-mobile.png">
  <img src="docs/images/access-en-light.png" alt="Somebody at work signs in with Entra ID to reach the portal, which reads its documents and secrets over a private network and sends its logs to Microsoft Sentinel.">
</picture>

## Who gets in

Except for two emergency accounts, nobody is an administrator all day. The role belongs to an empty group and you get into it through PIM, with MFA and a reason. For Global Administrator another admin has to approve it, and it's one hour at most.

A bad Conditional Access policy can lock out the whole company in a second. There are six here and a new deployment doesn't switch on any. You move each one through `off`, `report_only`, `pilot` and `everyone`, in the order of the [rollout guide](docs/rollout.md), except the one about registering MFA methods, which skips `report_only` because Entra ID doesn't evaluate it there.

The two emergency accounts stay out of all six. They're created by hand, because if Terraform managed them, whoever got control of Terraform would have them too. The code only looks at them before switching a policy on:

```hcl
precondition {
  condition     = var.rollout[each.key] == "off" || length(local.emergency.members) >= 2
  error_message = "The emergency group needs at least two accounts."
}
```

With the `"off" ||` you can still switch one off when those accounts are wrong.

The biggest gap is an infected laptop, nothing here can tell and you need Intune for that. [Threats](docs/threats.md) goes through seven other cases and what gets past in each one.

## The portal

It's an empty web app, and I haven't solved how to publish anything in it with the publishing site closed to everybody. The page is on the internet with Entra ID in front, but the documents and secrets have no public address. The portal can only talk to them and to Entra ID, which a normal network rule does for free. The day it has to call a supplier you need to filter by name, and that costs money:

```hcl
allowed_hosts = ["api.supplier.example"]
```

That line creates an Azure Firewall, about 270 € a month. By default the list is empty, and so is the Key Vault until some supplier sends a password. The portal itself uses a managed identity.

## Alerts

Sentinel has six rules, and the text of each one says what to do first. They go off when somebody uses an [emergency account](detections/emergency-account-used), changes the [sign-in rules](detections/conditional-access-changed), gets a role [outside PIM](detections/privilege-outside-pim), [hands out](detections/power-handed-out) a role or a new way into an application, signs in with a [device code](detections/device-code-sign-in), or touches [roles, network or logs](detections/controls-changed-in-azure) in Azure outside the pipelines (a deletion counts even from a pipeline). They don't see the background sign-ins that only renew a session, not even on an emergency account.

Somebody could switch those rules off too, and there are eleven more outside Sentinel that send an email if anybody touches the log exports or the rules, or deletes the workspace, pipelines included. They can't see the Entra ID export, and for that one the email comes after 24 hours without a single sign-in or change.

## The three layers

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-en-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-en-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/layers-en-light-mobile.png">
  <img src="docs/images/layers-en-light.png" alt="1-foundation is applied by hand while another administrator reads the plan, and 2-security and 3-portal are deployed from GitHub after an approval.">
</picture>

- [`1-foundation`](1-foundation) has the administrators, the logs, the Azure Policy guardrails and the identity of each pipeline. One person applies it by hand with another one reading the plan.
- [`2-security`](2-security) is Conditional Access and the Sentinel alerts. Its pipeline can switch both off, so protect it like an administrator account.
- [`3-portal`](3-portal) is the web app, its documents and its network.

The GitHub workflow that deploys the last two isn't written, there's only the identity each pipeline would use, with no password. Entra ID takes GitHub's token if it comes from one environment and from `main`, and it recognises the repository by its numeric ID, because somebody could take over the name.

## Try it

You don't need an Azure account, only Terraform 1.17 and Python 3.11 or later:

```bash
git clone https://github.com/fernandoirun/azure-zero-trust-baseline
cd azure-zero-trust-baseline
terraform -chdir=2-security init -backend=false
terraform -chdir=2-security test
python scripts/plan_rules.py 2-security
python scripts/mutate.py 2-security
```

CI does the same with the three layers on every change. [A script](scripts/plan_rules.py) goes over every resource in the plan, and the last command puts in mistakes one at a time, like a role that's too big. There are [145](testing/mutations) in the three layers. CI fails if nothing catches one. The providers in `terraform test` are simulated. They don't notice a missing permission or a name that's already taken, and the first real `apply` will find something.

The alerts run on [Microsoft's Kusto engine](scripts/run_detections.py) with invented events, attacks and ordinary days. You need Docker:

```bash
docker run -d -e ACCEPT_EULA=Y -m 4G -p 127.0.0.1:8080:8080 mcr.microsoft.com/azuredataexplorer/kustainer-linux
python scripts/run_detections.py
```

## Cost

Calculated with the list prices of France Central on 24 December 2026, without VAT:

| | Per month |
|---|---|
| Portal, private network, documents and vault | about 27 € |
| The same with the firewall | about 297 € |
| Logs and alerts for 25 people, without the firewall | about 3 €, estimated |

Licences are extra. Conditional Access needs Entra ID P1, which comes with Microsoft 365 Business Premium, and PIM needs P2 for the four or five people who administer or approve.

## Author

[Fernando Irún](https://github.com/fernandoirun). I did a seven-month internship between cloud security and the SOC, and nothing here comes from it, it's all from public documentation, mostly Microsoft's. Now I build agents and automations for small businesses at [Legium](https://legium.studio).

MIT licence.
