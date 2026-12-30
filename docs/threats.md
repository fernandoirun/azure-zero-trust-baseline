**[Leer en español](threats.es.md)** · [Back to the README](../README.md)

# Threats

Each case starts when something has already gone wrong, and ends with what is not covered.

This assumes the six sign-in rules are already at `everyone`. Until then, each one protects only the people it has reached.

## Stolen employee password

The password is not enough, because every sign-in needs MFA, from the office too (CA02). Old protocols, which cannot ask for MFA, are closed (CA01). The thief cannot register their own phone as a second factor either, because that needs MFA as well (CA06).

If the person approves a prompt that is not theirs, the thief gets in as that person and reaches what that person reaches. That does not include Azure (CA04) or any administrator role.

## Device code phishing

The thief calls and says "type this code to join the meeting". Signing in with a code from another device is blocked (CA05), and trying it raises an alert.

A fake page that passes everything on to the real one and keeps the session would still work. Administrators are covered, because a passkey does not work on a page with another address (CA03), but everybody else is not. The next step would be passkeys for all.

## Stolen administrator session

- That account can do nothing until it asks for the role. For tier 0, another administrator has to approve it.
- The role goes away on its own after one, four or eight hours. The more it can do, the sooner it goes.
- Giving a role by hand raises an alert, even through PIM and even with an end date. So does a new password for an application, or touching the sign-in rules, the guardrails or the logs.

If the thief is inside while the role is active, they have it too, for as long as it lasts. In tiers 1 and 2 nobody has to approve, so the thief may activate the role alone, and all you get is an email.

## Control of the repository

- No pipeline has a password to steal. Entra ID only accepts a token from one environment and the main branch of this repository, so pushing another branch is not enough.
- The portal's pipeline reaches the portal's resource group, its identity and its own state. It may send logs to the workspace, but it cannot read or delete them. Neither pipeline can give itself Entra roles or application permissions.
- Any change to a sign-in rule or to a detection sends an email afterwards, even when the pipeline makes it.

This is the most serious case. The `security` pipeline can switch off the sign-in rules and the alerts, because it manages them. Whoever can approve that environment, or administers the repository, is tier 0 and has to be protected like that. The portal's pipeline can run code as the portal, so it can read every document in it.

## Access to the portal's code

The portal's identity reads and writes its own files and reads its own secrets. It has no role in Entra ID and cannot touch anything else in Azure. It has no way out to the internet, except to Entra ID and to the names on the list.

The thief gets the portal's documents, because the portal needs them. There are also two slow ways to take data out, a little at a time: `login.microsoftonline.com` is the same address for every company in the world, and nobody filters the names the portal asks DNS for.

## Mass deletion

- The files and the vault keep what was deleted for a while, and the vault cannot be purged before that.
- The logs are in another resource group, out of reach of the portal's pipeline.
- The guardrails refuse to create public storage, shared keys or resources in another region, once each one has been moved from reporting to blocking.

There is no copy outside this subscription. An Owner with time can delete everything, and deleting the security resource group takes the logs, the rules and the last alerts in one go.

## Locked out by a rule

Two emergency accounts stay out of every rule, and Terraform refuses to switch a rule on without them. A new deployment switches nothing on, and the [plan](rollout.md) moves each rule one phase at a time. Switching a rule off is always allowed.

The keys of those accounts have to be tested every 90 days. If nobody does it, they may not work when they are needed. Microsoft can also add its own policies to a tenant, and those do not know the exclusions made here.

## Limits

There are three things I can only find out by applying this to a real tenant:

- Whether deleting the Entra ID log export is written anywhere that can be watched. I found no document that says so. There is an email, though, when those logs have been silent for a whole day.
- How long the first events take to arrive in a new tenant. Microsoft says up to three days.
- Whether Microsoft Graph's limit for Conditional Access, one request a second, makes the first deployment slow or makes it fail.
