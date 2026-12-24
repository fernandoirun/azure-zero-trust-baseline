**[Leer en español](threats.es.md)** · [Back to the README](../README.md)

# What could go wrong, what stops it and what is left

The starting point is that somebody is already inside. Every case says what the thief has, what stops them and, in the last line, what does not.

This assumes the six sign-in rules are already at `everyone`. Until then, each one protects only the people it has reached.

## They have an employee's password

- It is not enough: every sign-in needs MFA, from the office too (CA02).
- Old protocols, which cannot ask for MFA, are closed (CA01).
- They cannot register their own phone as a second factor: that needs MFA as well (CA06).

**What is left.** If the person approves a prompt that is not theirs, the thief gets in as that person. They reach what that person reaches: not Azure (CA04), and no administrator role.

## They call and say "type this code to join the meeting"

- Signing in with a code from another device is blocked (CA05), and trying it raises an alert.

**What is left.** A fake page that passes everything on to the real one and keeps the session. Administrators are covered, because a passkey does not work on a page with another address (CA03). Everybody else is not. The next step would be passkeys for all.

## They have an administrator's session

- That account can do nothing until it asks for the role. For tier 0, another administrator has to approve it.
- The role goes away on its own after one, four or eight hours: the more it can do, the sooner.
- Giving anybody a role by hand raises an alert, even through PIM and even with an end date. So does a new password for an application, or touching the sign-in rules, the guardrails or the logs.

**What is left.** If they are inside while the role is active, they have it too, for as long as it lasts. In tiers 1 and 2 nobody approves, so a thief with the session may activate it alone: an email tells you. An alert does not stop anything.

## They control the repository

- No pipeline has a password to steal. Entra ID only accepts a token from one environment and the main branch of this repository, so pushing another branch is not enough.
- The portal's pipeline reaches the portal's resource group, its identity and its own state, and may send logs to the workspace, not read or delete them. Neither of the two can give itself Entra roles or application permissions.
- Any change to a sign-in rule or to a detection sends an email, even when the pipeline makes it.

**What is left.** The most serious case here. The `security` pipeline can switch off the sign-in rules and the alerts: it has to, because it manages them. Whoever can approve that environment, or administers the repository, is tier 0 and has to be protected like that. The portal's pipeline can run code as the portal, so it can read every document in it. The email tells you afterwards.

## They get into the portal's code

- The portal's identity reads and writes its own files and reads its own secrets. It has no role in Entra ID and cannot touch anything else in Azure.
- It has no way out to the internet, except to Entra ID and to the names on the list.

**What is left.** They have the portal's documents, because the portal needs them. And two slow ways out: `login.microsoftonline.com` is the same address for every company in the world, and nobody filters the names the portal asks DNS for. A patient thief can use either to get data out a little at a time.

## Somebody deletes everything

- The files and the vault keep what was deleted for a while, and the vault cannot be purged before that.
- The logs are in another resource group, out of reach of the portal's pipeline.
- The guardrails refuse to create public storage, shared keys or resources in another region, once each one has been moved from reporting to blocking.

**What is left.** There is no copy outside this subscription. An Owner with time can finish everything off, and deleting the security resource group takes the logs, the rules and the last alerts in one go.

## We lock ourselves out

- Two emergency accounts stay out of every rule, and Terraform refuses to switch a rule on without them.
- A new deployment switches nothing on, and the [plan](rollout.md) moves each rule one phase at a time.
- Switching a rule off is always allowed.

**What is left.** If nobody tests the keys every 90 days, one day they will not work. Microsoft can add its own policies to a tenant, and those do not know our exclusions.

## Things we do not know

- Whether deleting the Entra ID log export is written anywhere we can watch. We found no document that says so. What we do have is an email when those logs have been silent for a whole day.
- How long the first events take to arrive in a new tenant. Microsoft says up to three days.
- Whether Microsoft Graph's limit for Conditional Access, one request a second, makes the first deployment slow or makes it fail.

Only a real tenant can answer these.
