**[Leer en español](threats.es.md)** · [Back to the README](../README.md)

# Threats

Seven things that can go wrong, with the six sign-in rules already at `everyone`. Before that they only protect some people.

## Stolen employee password

The password isn't enough. Every sign-in asks for MFA, in the office too (CA02), and the old protocols that can't ask for it are blocked (CA01). Registering another phone needs MFA as well (CA06).

The problem is when the person approves a prompt that isn't theirs. Then the thief is in, although without Azure (CA04) or any administrator role.

## Device code phishing

Somebody calls and says "type this code to join the meeting". That's blocked (CA05), and trying it raises an alert.

A fake page that passes everything on to the real one and keeps the session does work with ordinary employees. Administrators use passkeys, which don't work on another address (CA03). The next step would be passkeys for all.

## Stolen administrator session

The account can't do anything until it asks for the role. In tier 0 another administrator has to approve it, and it lasts an hour. In tiers 1 and 2 it lasts four or eight and nobody approves it. The thief can activate it alone and all you get is an email. If they're inside while a role is active, they have it too.

Giving a role by hand raises an alert, even through PIM.

## Control of the repository

This is the worst one. The `security` pipeline manages the sign-in rules and the alerts, and it can switch them off. The email comes when it's done. Whoever approves that environment or administers the repository has to be protected as tier 0.

With the portal's pipeline you can run code as the portal and read all its documents. You can stop its logs too, but that sends an email. The ones already stored can't be deleted.

There's no password to steal in either of them, and pushing another branch doesn't work because Entra ID only accepts tokens from `main`.

## Access to the portal's code

The thief gets the portal's documents, because the portal needs them. The rest of Azure is out of reach.

There are two slow ways to take data out. `login.microsoftonline.com` is the same address for every company in the world and the portal has to reach it. And nobody filters the names it asks DNS for.

## Mass deletion

Deleted files and secrets can be recovered for a while, and the portal's pipeline can't delete the logs already stored. But there's no copy outside the subscription. An Owner with time can delete everything, and deleting the security resource group takes the logs, the rules and the last alerts in one go.

## Locked out by a rule

Two emergency accounts stay out of every rule, and Terraform won't switch a rule on without them. Their keys have to be [tested every 90 days](rollout.md), or one day they won't work. Microsoft can also add its own policies to the tenant, and those don't know about these accounts.

## What I can't know without a real tenant

If deleting the Entra ID log export is written anywhere you can watch, because I haven't found any document that says it. I also don't know if Microsoft Graph's limit for Conditional Access, one request a second, makes the first deployment fail or only makes it slow.
