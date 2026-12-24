**[Leer en español](README.es.md)**

# azure-zero-trust-baseline

[![ci](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml/badge.svg)](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml)

Terraform for a 25-person company on Azure, so that one stolen password does not give away everything. **Being inside the network proves nothing here.** Every person, pipeline and program has to say who it is and gets only what it needs. Administrators get it for a few hours.

> [!IMPORTANT]
> This has never been applied to a real tenant (a company's own space in Microsoft), and Lumen Electrical, the company, is invented. What is checked on every change, without an Azure account, is [further down](#what-is-checked), next to what that does not prove.

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/access-en-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/access-en-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/access-en-light-mobile.png">
  <img src="docs/images/access-en-light.png" alt="Somebody at work, from any network, goes through Entra ID, Microsoft's sign-in service, to reach the portal. The portal reaches documents and secrets over a private network with no public address. It can only call another company through a firewall that has its name on a list. The logs go to Microsoft Sentinel, which raises six alerts, and a person decides.">
</picture>

[Three layers](#three-layers-and-no-pipeline-gives-itself-more-power) · [Five decisions](#five-decisions-and-why) · [What is checked](#what-is-checked) · [Try it](#try-it-without-an-azure-account) · [Costs](#what-it-costs) · [Limits](#what-it-does-not-do)

## Three layers, and no pipeline gives itself more power

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-en-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-en-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/layers-en-light-mobile.png">
  <img src="docs/images/layers-en-light.png" alt="One administrator applies 1-foundation by hand while another reads the plan. An administrator approves each deployment of 2-security, and whoever runs the portal approves each deployment of 3-portal. Both deploy from GitHub with no password.">
</picture>

- **[`1-foundation`](1-foundation)** hands out power: who can be an administrator and for how long, what each pipeline may touch, the guardrails (Azure Policy rules) and the logs. No pipeline runs it.
- **[`2-security`](2-security)** decides who gets in and what wakes us up: the sign-in rules, which Microsoft calls Conditional Access, and the alerts. Its pipeline can switch both off, so it has to be protected like an administrator.
- **[`3-portal`](3-portal)** is the portal, its documents and its network. Its pipeline can break the portal and read its documents, and it can stop its logs, which sends an email. It cannot give itself a role, remove a guardrail or delete the logs already stored.

The deployment workflow is not written yet. What exists is the identity each pipeline would use, and what it may do.

## Five decisions, and why

### 1. Administrator for one hour

Nobody is an administrator when they arrive in the morning. The role belongs to an empty group, and you enter it by asking PIM, Microsoft's tool for lending a role for a while. It asks for a second factor (MFA) and a reason, and the more the role can do, the shorter the loan.

```hcl
tier0 = {
  what        = "Identity and the whole subscription"
  max         = "PT1H"
  approval    = true # by another tier 0 administrator
  entra_roles = ["Global Administrator"]
  # …
}
```

Each administrator should have a separate account for this, so that the one they read email with cannot become administrator.

[`1-foundation/admins.tf`](1-foundation/admins.tf)

### 2. The last key is not in Terraform

Two emergency accounts are left out of every sign-in rule, because one day a rule will be wrong. A person creates them by hand: if Terraform managed them, whoever controlled Terraform would have the last key too. What Terraform does is look at them, and refuse to switch anything on if they are not ready:

```hcl
precondition {
  condition     = var.rollout[each.key] == "off" || length(local.emergency.members) >= 2
  error_message = "The emergency group needs at least two accounts."
}
```

`"off" ||` matters as much as the rest. On the bad day, what you need is to switch a rule off.

[`2-security/conditional-access.tf`](2-security/conditional-access.tf)

### 3. A new deployment switches nothing on

A sign-in rule can lock out a whole company in a second. Each of the six has its own phase, `off`, `report_only`, `pilot` or `everyone`, and starts in one of the first two. The plan is to move them one step at a time, with a pull request for each step. One of them cannot be rehearsed, because Entra ID does not evaluate that kind of rule in report-only mode, and the code rejects that phase for it.

[How to roll it out without locking everybody out](docs/rollout.md)

### 4. No firewall until there is a name to read

The portal's data has no public address, and the portal can only talk to it and to Entra ID. Azure keeps a list of Entra ID's addresses, so a free network rule is enough. The day it has to call a supplier, addresses are no longer enough and names have to be read. Then, and only then, the firewall appears:

```hcl
allowed_hosts = ["api.supplier.example"]
```

That line costs about 270 € a month. The default is an empty list.

[`3-portal/network.tf`](3-portal/network.tf)

### 5. No passwords to steal

- GitHub deploys with a token that Entra ID accepts only from one environment and the main branch of one repository, by their permanent numbers. Taking over the repository's name is not enough.
- No access key opens the Terraform state. Each pipeline can open its own container and no other.
- The portal proves who it is with its managed identity, an account that Azure looks after, so there is no secret to renew.
- The Key Vault is empty on purpose. It is there for the first supplier who sends a password.

[`1-foundation/pipelines.tf`](1-foundation/pipelines.tf) · [`1-foundation/portal-identity.tf`](1-foundation/portal-identity.tf)

## The six alerts

Six rules in Sentinel, for the things that should never happen on an ordinary day. Each one says in its own text what to do first, because whoever reads it at three in the morning is not going to look for a document.

| Alert | What it sees |
|---|---|
| [Emergency account used](detections/emergency-account-used) | Somebody signed in, or tried to, with one of the last keys |
| [Sign-in rules changed](detections/conditional-access-changed) | Any change to a Conditional Access policy, even by the pipeline |
| [Privilege given outside PIM](detections/privilege-outside-pim) | An administrator who did not ask for it |
| [Power handed out](detections/power-handed-out) | A role given through PIM without asking, a change in PIM's own rules, somebody taking control of every subscription, or a new way into an application |
| [Device code sign-in](detections/device-code-sign-in) | The trick of "type this code to join the meeting" |
| [A control changed in Azure](detections/controls-changed-in-azure) | Roles, guardrails, network or logs touched outside the pipelines, or deleted by anybody |

Each folder has the query, the rule and the events it is tested with: attacks that have to raise it and ordinary days that must not. Sentinel opens an incident and tells nobody, so another rule sends an email whenever one of the six goes off.

And who watches the alarm? Eleven more alerts do not go through Sentinel. They send an email if somebody touches a log export, a detection or the rule that sends the emails, deletes the workspace or one of these alerts, disconnects Sentinel or mutes its incidents, even if a pipeline does it. The Entra ID export is out of their reach, so one last rule notices the silence, a day later: 24 hours without a single sign-in or change.

## What is checked

On every change, on a clean machine, **without an Azure account or Azure credentials**:

| What it says here | How it is checked |
|---|---|
| The configuration is what it claims to be | `terraform test`, with the three layers planned against simulated providers |
| No kind of resource goes unreviewed | [Rules](scripts/plan_rules.py) over the whole plan. Each kind of resource has its own rule or is on a short list of harmless ones, and a new kind is a failure |
| The tests are worth something | [145 mistakes made on purpose](testing/mutations), one at a time: a missing exclusion, a role that is too big, a door left open. Each one has to be caught, and for the right reason |
| The alerts go off when they should | [Microsoft's own Kusto engine](scripts/run_detections.py), which runs Sentinel's query language, on 64 invented events: 50 have to raise an alert and 14 must not. Then each rule is broken on purpose, and every name on its lists taken out, and it has to stop passing |
| The guardrails exist and accept our settings | Compared with [Microsoft's own definitions](scripts/check_policies.py), pinned to one commit |
| Common mistakes are looked for | TFLint and Trivy. The warnings we ignore are [written down with the reason](.trivyignore.yaml) |

**What this does not prove.** A simulated provider accepts things Azure would refuse: a name already taken, a permission still missing, a region without that service. The invented events are shaped like Microsoft's documentation, not copied from a real log. The first real `apply` will find something, which is why the [rollout guide](docs/rollout.md) goes slowly.

## Try it without an Azure account

You need Terraform 1.17 and Python 3.11 or later (`python3` on Linux and macOS). It creates nothing and asks for no password. The first time it downloads about 70 MB, which take up about 300 MB on disk.

```bash
git clone https://github.com/fernandoirun/azure-zero-trust-baseline
cd azure-zero-trust-baseline
terraform -chdir=2-security init -backend=false
terraform -chdir=2-security test
python scripts/plan_rules.py 2-security
python scripts/mutate.py 2-security
```

The alerts need Docker, for Microsoft's emulator:

```bash
docker run -d -e ACCEPT_EULA=Y -m 4G -p 127.0.0.1:8080:8080 mcr.microsoft.com/azuredataexplorer/kustainer-linux
python scripts/run_detections.py
```

## What it costs

List prices in France Central on 24 December 2026, without VAT, calculated and not billed:

| | Per month |
|---|---|
| Portal, private network, documents and vault | about 27 € |
| The same, once it has to call another company | about 297 € |
| Logs and alerts, for 25 people | about 3 €, estimated |

The log estimate is for the portal without the firewall, which writes a lot more. Licences are not included. Conditional Access needs Entra ID P1, which Microsoft 365 Business Premium includes. PIM needs P2, only for the four or five people who administer or approve.

## What it does not do

- **There is no application in the portal.** This builds the empty web app and what protects it. How to publish something in it is not solved: its publishing site is closed to everybody.
- **It does not look at the computer.** It knows who you are, not whether your laptop is infected. That is Intune, and it is the biggest gap here.
- **It does not react to risk.** Sign-in and user risk policies need P2 for everybody.
- **A stolen session still works** until it expires or somebody revokes it. Binding it to the device needs registered devices, which is another project.
- **It does not read the background sign-ins**, the ones an application makes to renew a session. For 25 people that log would cost about 13 € a month. A stolen session of an emergency account that only renews itself would raise no alert.
- **A Global Administrator can undo all of it.** That is why the role is lent for an hour, and why the two emergency accounts raise an alert when they sign in.
- **The portal has no web application firewall.** Only people from the company reach it, after signing in.

[What could go wrong, what stops it and what is left](docs/threats.md)

## Who made this

[Fernando Irún](https://github.com/fernandoirun). I did a seven-month internship in cloud security, on identity and Zero Trust, and I build agents and automations for small businesses at [Legium](https://legium.studio). Nothing here comes from that internship: it is all from public documentation, mostly Microsoft's.

It is written with Claude Code. I decide what it has to do and what it must never do. What an AI writes looks right before it is right, and that is why there are more lines of checks here (tests, deliberate mistakes and scripts) than of configuration.

MIT licence.
