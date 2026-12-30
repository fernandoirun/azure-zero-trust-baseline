**[Leer en español](README.es.md)**

# azure-zero-trust-baseline

[![ci](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml/badge.svg)](https://github.com/fernandoirun/azure-zero-trust-baseline/actions/workflows/ci.yml)

Terraform for a 25-person company on Azure, so that one stolen password does not give away everything. Being connected to the company's network is not enough to get in. Every person, pipeline and program has to say who it is and gets only what it needs, and administrators get it only for a few hours.

> [!IMPORTANT]
> This has never been applied to a real tenant (a company's own space in Microsoft), and Lumen Electrical, the company, is invented. The [tests](#tests) run on every change, without an Azure account, and that section also says what they do not prove.

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/access-en-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/access-en-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/access-en-light-mobile.png">
  <img src="docs/images/access-en-light.png" alt="Somebody at work, from any network, goes through Entra ID, Microsoft's sign-in service, to reach the portal. The portal reaches documents and secrets over a private network with no public address. It can only call another company through a firewall that has its name on a list. The logs go to Microsoft Sentinel, which raises six alerts, and a person decides.">
</picture>

[Layers](#layers) · [Decisions](#decisions) · [Tests](#tests) · [Try it](#try-it-without-an-azure-account) · [Cost](#cost) · [Limits](#limits)

## Layers

<picture>
  <source media="(min-width: 601px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-en-dark.png">
  <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/layers-en-dark-mobile.png">
  <source media="(max-width: 600px)" srcset="docs/images/layers-en-light-mobile.png">
  <img src="docs/images/layers-en-light.png" alt="One administrator applies 1-foundation by hand while another reads the plan. An administrator approves each deployment of 2-security, and whoever runs the portal approves each deployment of 3-portal. Both deploy from GitHub with no password.">
</picture>

- [`1-foundation`](1-foundation): who can be an administrator and for how long, what each pipeline may touch, the guardrails (Azure Policy rules) and the logs. No pipeline runs this one.
- [`2-security`](2-security): the alerts and the sign-in rules, which Microsoft calls Conditional Access. Its pipeline can switch both off, so it has to be protected like an administrator.
- [`3-portal`](3-portal): the portal, its documents and its network. Its pipeline can break the portal and read its documents. It can also stop its logs, but that sends an email. It cannot remove a guardrail or delete the logs already stored.

Neither pipeline can give itself a role. The deployment workflow is not written yet: what exists is the identity each pipeline would use, and what it may do.

## Decisions

### Temporary administrators

By default, administrators do not have the role. It belongs to an empty group, and to enter it they ask PIM, Microsoft's tool for lending a role for a while. PIM wants a second factor (MFA) and a reason, and the more the role can do, the shorter the loan. Global Administrator lasts one hour at most:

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

### Emergency accounts

Two emergency accounts are left out of every sign-in rule, because one day a rule will be wrong. A person creates them by hand: if Terraform managed them, whoever controlled Terraform would have them too. Terraform only looks at them, and refuses to switch on a rule if they are not ready:

```hcl
precondition {
  condition     = var.rollout[each.key] == "off" || length(local.emergency.members) >= 2
  error_message = "The emergency group needs at least two accounts."
}
```

With the `"off" ||`, a rule can still be switched off when the accounts are not ready.

[`2-security/conditional-access.tf`](2-security/conditional-access.tf)

### Sign-in rules

A sign-in rule can lock out a whole company in a second, so a new deployment switches nothing on. Each of the six rules has its own phase (`off`, `report_only`, `pilot` or `everyone`) and starts in one of the first two. The plan is to move them one step at a time, with a pull request for each step. One of them cannot be rehearsed: Entra ID does not evaluate that kind of rule in report-only mode, and the code rejects that phase for it.

[How to roll it out without locking everybody out](docs/rollout.md)

### Firewall

The portal's data has no public address, and the portal can only talk to it and to Entra ID. Azure keeps a list of Entra ID's addresses, so a free network rule is enough. If the portal has to call a supplier one day, it will need a firewall, which can read names and not only addresses. It is only created when there is a name on this list:

```hcl
allowed_hosts = ["api.supplier.example"]
```

That line costs about 270 € a month. By default, the list is empty.

[`3-portal/network.tf`](3-portal/network.tf)

### Passwords and keys

GitHub deploys with a token, without a password. Entra ID accepts it only from one environment and the main branch of one repository. It knows the repository by its permanent numbers, so taking over the name is not enough. No access key opens the Terraform state, and each pipeline can only open its own container.

The portal signs in with its managed identity, an account that Azure looks after, so there is no secret to renew. The Key Vault is empty on purpose: it is there for the first supplier who sends a password.

[`1-foundation/pipelines.tf`](1-foundation/pipelines.tf) · [`1-foundation/portal-identity.tf`](1-foundation/portal-identity.tf)

## The six alerts

Six rules in Sentinel, for things that should never happen on an ordinary day. The text of each alert says what to do first.

| Alert | What it sees |
|---|---|
| [Emergency account used](detections/emergency-account-used) | Somebody signed in, or tried to, with one of the two emergency accounts |
| [Sign-in rules changed](detections/conditional-access-changed) | Any change to a Conditional Access policy, even by the pipeline |
| [Privilege given outside PIM](detections/privilege-outside-pim) | Somebody is an administrator without having asked for it |
| [Power handed out](detections/power-handed-out) | A role given through PIM without asking, a change in PIM's own rules, somebody taking control of every subscription, or a new way into an application |
| [Device code sign-in](detections/device-code-sign-in) | The trick of "type this code to join the meeting" |
| [A control changed in Azure](detections/controls-changed-in-azure) | Roles, guardrails, network or logs touched outside the pipelines, or deleted by anybody |

Each folder has the query, the rule and the events it is tested with, both attacks and ordinary days. Sentinel opens an incident but tells nobody, so another rule sends an email whenever one of the six goes off.

Somebody could also switch these alerts off, so there are eleven more that do not go through Sentinel. They send an email if somebody touches a log export, a detection or the rule that sends the emails, deletes the workspace or one of these alerts, disconnects Sentinel or mutes its incidents, even if a pipeline does it. They cannot see the Entra ID export. For that there is one last rule, which goes off after 24 hours without a single sign-in or change.

## Tests

They run on every change, on a clean machine, **without an Azure account or Azure credentials**. Counting the deliberate mistakes and the scripts, there are more lines of checks here than of configuration.

| What is checked | How |
|---|---|
| The configuration | `terraform test`, with the three layers planned against simulated providers |
| Every kind of resource | [Rules](scripts/plan_rules.py) over the whole plan. Each kind of resource has its own rule or is on a short list of harmless ones, and a new kind is a failure |
| The tests themselves | [145 mistakes made on purpose](testing/mutations), one at a time, such as a missing exclusion or a role that is too big. Each one has to make a check fail, with the error that was expected |
| The alerts | [Microsoft's own Kusto engine](scripts/run_detections.py), which runs Sentinel's query language, on 64 invented events: 50 have to raise an alert and 14 must not. Then each rule is broken on purpose, and every name on its lists taken out, and the test has to fail |
| The guardrails | Compared with [Microsoft's own definitions](scripts/check_policies.py), pinned to one commit. They have to exist and accept the values used here |
| Common mistakes | TFLint and Trivy. The ignored warnings are [written down with the reason](.trivyignore.yaml) |

The simulated providers accept things that Azure would refuse, such as a name already taken or a region without that service, and they do not notice a missing permission. The invented events are shaped like Microsoft's documentation and are not copied from a real log. The first real `apply` will find something, so the [rollout guide](docs/rollout.md) goes slowly.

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

## Cost

List prices in France Central on 24 December 2026, without VAT, calculated and not billed:

| | Per month |
|---|---|
| Portal, private network, documents and vault | about 27 € |
| The same, once it has to call another company | about 297 € |
| Logs and alerts, for 25 people | about 3 €, estimated |

The log estimate is for the portal without the firewall, which writes a lot more. Licences are not included. Conditional Access needs Entra ID P1, which Microsoft 365 Business Premium includes. PIM needs P2, only for the four or five people who administer or approve.

## Limits

- There is no application in the portal. This builds the empty web app and what protects it. How to publish something in it is not solved, because its publishing site is closed to everybody.
- It checks who you are, but it cannot tell if your laptop is infected. Intune does that, and it is the biggest gap here.
- There are no rules for sign-in risk or user risk. Those policies need P2 for everybody.
- A stolen session still works until it expires or somebody revokes it. Binding it to the device needs registered devices, which is another project.
- The background sign-ins, the ones an application makes to renew a session, are not read. For 25 people that log would cost about 13 € a month. A stolen session of an emergency account that only renews itself would raise no alert.
- A Global Administrator can undo all of it, although the role is lent for an hour and the two emergency accounts raise an alert when they sign in.
- The portal has no web application firewall. Only people from the company reach it, after signing in.

[Threats](docs/threats.md) goes through seven cases, with what stops each one and what does not.

## Who made this

[Fernando Irún](https://github.com/fernandoirun). I did a seven-month internship in cloud security, on identity and Zero Trust, and I build agents and automations for small businesses at [Legium](https://legium.studio). Nothing here comes from that internship: it is all from public documentation, mostly Microsoft's.

MIT licence.
