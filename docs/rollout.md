**[Leer en español](rollout.es.md)** · [Back to the README](../README.md)

# How to roll it out without locking everybody out

In March 2026 a company [locked out all its administrators](https://learn.microsoft.com/en-us/answers/questions/5810621/locked-out-due-conditional-access-policy) with a sign-in rule and needed about two weeks to get back in. This is the order I'd follow to avoid that. I haven't run it on a real tenant.

Tier 0 is whoever controls everybody's identity or the whole subscription.

## 1. Before any Terraform

1. **Passkeys and Temporary Access Pass.** Switch them on in Entra ID yourself, the code doesn't. Without the second one, new employees can't register once CA06 is on.
2. **Two emergency accounts.** Cloud-only, on `*.onmicrosoft.com`, with Global Administrator permanently active. Each one has its own FIDO2 key, kept in a different place and of a kind administrators don't use every day. Their IDs are `emergency_account_ids`.
3. **Their group.** Role-assignable, which can only be chosen when you create it. Those two accounts and nobody else. Its ID is `emergency_group_id`.
4. **Sign in with both** and check that they're Global Administrators. Repeat it every 90 days.
5. **A separate account for each administrator**, with a passkey or Windows Hello already registered. CA03 and CA04 only accept phishing-resistant MFA, and a Temporary Access Pass isn't.
6. **Two more groups**: who can open the portal, and the few people who try each rule first.

Terraform won't switch a rule on if there are fewer than two emergency accounts, if one is disabled or if a lesser administrator could change the group. It doesn't check their role or their keys. That's step 4.

## 2. The foundation

One person applies this with somebody else reading the plan. They have to be Global Administrator, Owner of the subscription and on the tier 0 list.

The Azure half uses `az login`. If you get `AuthorizationFailed` on `microsoft.aadiam`, [elevate your access](https://learn.microsoft.com/en-us/azure/role-based-access-control/elevate-access-global-admin) and give yourself this role. Remove both when you finish.

```bash
az role assignment create --role Contributor --scope /providers/Microsoft.aadiam --assignee <your account>
```

The Entra ID half needs its own application, because the Azure CLI [can't manage PIM for Groups](https://github.com/Azure/azure-cli/issues/22775):

```bash
cd 1-foundation
openssl req -x509 -newkey rsa:2048 -nodes -days 7 -subj "/CN=setup-foundation" -keyout setup.key -out setup.crt
openssl pkcs12 -export -inkey setup.key -in setup.crt -out setup.pfx -passout pass:
```

Register it, upload `setup.crt` and give it these **application** permissions of Microsoft Graph, with admin consent:

- `Application.ReadWrite.All`
- `AppRoleAssignment.ReadWrite.All`
- `DelegatedPermissionGrant.ReadWrite.All`
- `Directory.Read.All`
- `Group.ReadWrite.All`
- `PrivilegedEligibilitySchedule.ReadWrite.AzureADGroup`
- `RoleManagement.ReadWrite.Directory`
- `RoleManagementPolicy.ReadWrite.AzureADGroup`

The first run keeps the state on your computer:

```bash
cp terraform.tfvars.example terraform.tfvars   # and fill it in
printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf
terraform init
terraform apply
```

Repeat `terraform apply` until it says `No changes`. Entra ID sometimes [keeps its own PIM rules](https://github.com/hashicorp/terraform-provider-azuread/issues/1517) on a new group.

Now move the state. Ask for the role in PIM, have the other administrator approve it, sign in again and wait up to ten minutes.

```bash
az login
rm backend_override.tf
terraform init -migrate-state -backend-config="storage_account_name=THE NAME IN THE PLAN" \
  && terraform state list \
  && rm terraform.tfstate terraform.tfstate.backup
```

And clean up:

1. Delete the application, which can make anybody an administrator, and delete it again from *Deleted applications*. Delete the three `setup` files.
2. Remove your permanent Global Administrator and Owner roles.
3. Check who owns the administrator groups, because an owner can put people in. This has to print the two emergency accounts and nobody else:

```bash
for g in sg-tier0 sg-tier1 sg-tier2 sg-tier0-approvers sg-admin-accounts; do
  id=$(az ad group show --group "$g" --query id -o tsv)
  az rest --url "https://graph.microsoft.com/beta/groups/$id/owners" --query "value[].displayName" -o tsv # v1.0 hides applications
done
```

You need another application like that one for every later change. It's a nuisance.

## 3. GitHub

Create two environments, `security` and `portal`. In both: only from `main`, required reviewers, no self-review, and **administrators can't skip the rules**, which GitHub allows unless you say no.

A job on any branch can say it's in an environment. This puts the branch in the token too, and nothing deploys until you run it:

```bash
gh api -X PUT repos/OWNER/REPO/actions/oidc/customization/sub -F use_default=false \
  -f 'include_claim_keys[]=repo' -f 'include_claim_keys[]=context' -f 'include_claim_keys[]=ref'
```

Repositories from before 15 July 2026 also have to [switch on the permanent IDs](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims).

On a private repository, required reviewers need GitHub Enterprise. With Team, at least require a review on `main`. With the free plan don't run that command, because whoever can push to `main` could deploy. Apply `3-portal` by hand, and `2-security` with an application like the one in section 2, because `az login` can't write Conditional Access. Whoever administers the repository is tier 0 too.

The deployment workflow isn't here, you have to write it. The values for each layer come from `terraform output for_security` and `for_portal`. The first deployment of `2-security` leaves the six alerts on, five rules in `report_only` and CA06 `off`.

## 4. The sign-in rules, one phase at a time

One pull request per step. The code lets you jump phases.

1. **`report_only`, at least a week.** Look for `Report-only: Failure` in CA01 and CA05, and `Report-only: User action required` in the ones that ask for MFA. Ask who those people are.
2. **`pilot`, a week without calls.** A few people, one of them an administrator and another one not technical.
3. **`everyone`.** Tell them the day before.

**CA01 (old protocols) and CA02 (MFA for everybody) go first, on the same day.** Entra ID doesn't let you enable a policy with *security defaults* on, and you switch them off just before the pilot. That pilot lasts hours, because until CA02 reaches everyone, whoever is outside it has no MFA.

Then **CA05** (device codes), and then **CA06** (registering MFA), straight from `off` to `pilot` because it has no report-only.

**CA03 (administrators) and CA04 (managing Azure) go last**, once every administrator has signed in with a passkey. If a supplier manages your Azure, CA04 leaves them out until you trust their company's MFA.

Microsoft also creates policies in your tenant, and after a warning they switch themselves on. Terraform doesn't see them. Exclude the emergency group there too.

**To go back**, set the policy to `off` and deploy. It doesn't affect the pipeline. If there's no time, sign in with an emergency account, switch it off in the portal and then set it to `off` here too, or the next deployment will switch it on again.

## 5. The guardrails

They start by only reporting. When one has been clean for a week, add its name to `enforced_guardrails` and Azure will refuse whatever breaks it. `vault-logs` can only report.

## 6. The portal

Deploy `3-portal` and open it in a private window before letting people in. It has to ask who you are, let in an account from the group and refuse one that isn't. Don't try with a Global Administrator, Entra ID lets them in anyway.

Publish the application in a later step. The publishing site refuses everybody, and you'll have to open it to one address for a moment. The first deployment creates the web app a moment before it locks its door.
