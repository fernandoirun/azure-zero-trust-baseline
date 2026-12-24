**[Leer en español](rollout.es.md)** · [Back to the README](../README.md)

# How to roll it out without locking everybody out

The dangerous part of this project is not the attacker. It is switching on a sign-in rule on a Monday and finding out that nobody can get in to switch it off. It happens: in March 2026 a company [locked out every administrator](https://learn.microsoft.com/en-us/answers/questions/5810621/locked-out-due-conditional-access-policy) that way, and it took about two weeks to get back in.

So the order matters more than the code. Nothing here has been applied to a real tenant: this is the plan, not a diary.

These are the six sign-in rules, with the names used below:

| Rule | What it does |
|---|---|
| CA01 | Blocks old protocols, which cannot ask for MFA |
| CA02 | MFA for everybody, everywhere |
| CA03 | Administrators: MFA that a fake page cannot steal, and again every 4 hours |
| CA04 | Managing Azure: that same MFA, whoever you are |
| CA05 | Blocks signing in with a code from another device |
| CA06 | Registering a new MFA method needs MFA |

Tier 0 is whoever can control everybody's identity or the whole subscription.

## 1. By hand, before any Terraform

1. **Switch on passkeys and Temporary Access Pass** in Entra ID's authentication methods. This code does not do it, and without the second one CA06 leaves new employees unable to register.
2. **Two emergency accounts.** Cloud-only, on the `*.onmicrosoft.com` domain, with Global Administrator permanently active. Each one signs in with its own FIDO2 key, kept in a different place, and not of the kind the administrators use every day. Their IDs are `emergency_account_ids`.
3. **Their group.** Role-assignable, which can only be chosen when creating it. Put both accounts in and nobody else. Its ID is `emergency_group_id`.
4. **Sign in with both**, and check that both are Global Administrators. An emergency account nobody has tried may not work. Repeat it every 90 days.
5. **A separate account for each administrator**, with a passkey or Windows Hello already registered. A Temporary Access Pass is not enough for CA03 and CA04.
6. **Two more groups**: whoever may open the portal, and the handful of people who will try each rule first.

Terraform reads the emergency group and refuses to switch on a policy if there are fewer than two accounts, if one is disabled or if the group could be changed by a lesser administrator. It does not check whether they are Global Administrators or whether the key works. That is what step 4 is for.

## 2. The foundation

One person applies this layer from their computer, with somebody else reading the plan next to them. They need to be Global Administrator and Owner of the subscription, and to be on the tier 0 list.

**The Azure half** uses their own `az login`. For the log export of Entra ID, being Global Administrator should be enough: the provider asks for one more role only when an application signs in. If Azure answers `AuthorizationFailed` on `microsoft.aadiam`, give yourself that role, and expect to need it again for every later change:

```bash
az role assignment create --role Contributor --scope /providers/Microsoft.aadiam --assignee <your account>
```

To be able to give it you have to [elevate your access](https://learn.microsoft.com/en-us/azure/role-based-access-control/elevate-access-global-admin). Take both away as soon as you finish: from then on, that is one of the things the alerts watch.

**The Entra ID half** needs an application of its own, because the Azure CLI [is not allowed to manage PIM for Groups](https://github.com/Azure/azure-cli/issues/22775), whoever signs in. Make it a certificate that lasts a week:

```bash
cd 1-foundation
openssl req -x509 -newkey rsa:2048 -nodes -days 7 -subj "/CN=setup-foundation" -keyout setup.key -out setup.crt
openssl pkcs12 -export -inkey setup.key -in setup.crt -out setup.pfx -passout pass:
```

In Entra ID, register an application, upload `setup.crt` and give it these **application** permissions of Microsoft Graph, with admin consent:

- `Application.ReadWrite.All`
- `AppRoleAssignment.ReadWrite.All`
- `DelegatedPermissionGrant.ReadWrite.All`
- `Directory.Read.All`
- `Group.ReadWrite.All`
- `PrivilegedEligibilitySchedule.ReadWrite.AzureADGroup`
- `RoleManagement.ReadWrite.Directory`
- `RoleManagementPolicy.ReadWrite.AzureADGroup`

While it exists, that application can make anybody an administrator. It lives for as long as this section takes.

**Apply it.** The account that will keep the state does not exist yet, so the first run keeps it on your computer:

```bash
cp terraform.tfvars.example terraform.tfvars   # and fill it in
printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf
terraform init
terraform apply
```

Run `terraform apply` again until it says `No changes`. Entra ID sometimes [keeps its own PIM rules](https://github.com/hashicorp/terraform-provider-azuread/issues/1517) on a group it has just created, and then Terraform stops and says so.

**Move the state.** Being Owner does not let you read or write it: only tier 0 can. With your tier 0 account, ask for the role in PIM and have the other administrator approve it. Then sign in again and give it up to ten minutes. If this does not work, better to find out today. The copy on your computer is only deleted once the new one can be read.

```bash
az login
rm backend_override.tf
terraform init -migrate-state -backend-config="storage_account_name=THE NAME IN THE PLAN" \
  && terraform state list \
  && rm terraform.tfstate terraform.tfstate.backup
```

**Close the door behind you.**

1. Delete the application, and then delete it again from *Deleted applications*: until then it can be restored for 30 days. Delete the three `setup` files too.
2. Take your permanent Global Administrator and Owner roles away. From now on only the two emergency accounts are Global Administrators for good, and everybody else asks PIM.
3. Check who owns the administrator groups, because an owner can put people in. It has to print the two emergency accounts and nobody else:

```bash
for g in sg-tier0 sg-tier1 sg-tier2 sg-tier0-approvers sg-admin-accounts; do
  id=$(az ad group show --group "$g" --query id -o tsv)
  az rest --url "https://graph.microsoft.com/beta/groups/$id/owners" --query "value[].displayName" -o tsv # v1.0 hides applications
done
```

Every later change to this layer needs a new application like that one. It is a nuisance, and it means that nobody changes who has power on their own and in a hurry.

`terraform output for_security` and `terraform output for_portal` are what the other two layers ask for.

## 3. The two GitHub environments

Create `security` and `portal` in the repository settings. In each one: only from the `main` branch, with required reviewers, without self-review, and **without letting administrators skip the rules**, which GitHub allows unless you say no.

Then ask GitHub to write the branch in the token too. By default it only writes the environment, and a job on any branch can say it is in one:

```bash
gh api -X PUT repos/OWNER/REPO/actions/oidc/customization/sub -F use_default=false \
  -f 'include_claim_keys[]=repo' -f 'include_claim_keys[]=context' -f 'include_claim_keys[]=ref'
```

Until you do, no token matches and nothing deploys, which is the right way to fail. A repository created before 15 July 2026 also has to [switch on the permanent IDs](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims).

On a private repository, required reviewers need GitHub Enterprise. With the Team plan you can still protect `main` with a mandatory review. With the free plan you cannot, and then whoever can push to `main` can deploy: leave out the command above, so that no token matches. You can then run `3-portal` by hand. `2-security` does not work with `az login`, because the Azure CLI [cannot write Conditional Access either](https://github.com/Azure/azure-cli/issues/33062): it needs an application with a certificate, like the one in section 2, with the permissions and roles of the `security` pipeline.

Whoever administers the repository can change all this. Count them as tier 0.

This repository does not include the deployment workflow, because it has never deployed anything. Write it before you go on, with one job for each environment. The first deployment of `2-security` needs the values of `for_security`. It leaves the six alerts on, five rules in `report_only` and CA06 `off`.

## 4. The sign-in rules, phase by phase

Each policy goes through `off`, `report_only`, `pilot` and `everyone`, with a pull request for each step. The code does not force you to: it lets you choose any phase, and this order is up to you.

1. **`report_only`, at least a week.** Entra ID writes down what would have happened. In the two rules that block, CA01 and CA05, look for `Report-only: Failure`. In the ones that ask for MFA, look for `Report-only: User action required`. Ask who those people are.
2. **`pilot`.** A few people, including one administrator and somebody who is not technical. A week without calls, except CA01 and CA02.
3. **`everyone`.** Tell them the day before.

The order that hurts least:

- **CA01 and CA02 on the same day.** Entra ID does not let you enable a policy while Microsoft's *security defaults* are on, so switch them off just before the pilot. Keep that pilot to hours, not a week: until CA02 reaches everyone, whoever is outside it has no MFA.
- **CA05**, then **CA06**. CA06 has no rehearsal, because Entra ID does not evaluate that kind of policy in report-only mode. It goes from `off` straight to `pilot`.
- **CA03 and CA04 last**, once every administrator has signed in with a passkey. If an outside supplier manages your Azure, CA04 leaves them out until you trust the MFA of their company.

Also look at the policies Microsoft creates in your tenant. They switch themselves on after a warning, and Terraform does not see them: exclude the emergency group there too.

**The way back.** Set the policy to `off` and deploy. Policies for people do not affect the pipeline, so that door stays open. If there is no time, sign in with an emergency account, switch the policy off in the portal, and then set it to `off` here as well, or the next deployment will switch it on again.

## 5. The guardrails, one at a time

They are Azure Policy rules, and they start by reporting. After a day, look at what Azure says does not comply. When one of them has been clean for a week, add its name to `enforced_guardrails`. From then on Azure refuses whatever breaks it, whoever asks. The one called `vault-logs` can only report.

## 6. The portal

Deploy `3-portal` with the values of `for_portal`. Before letting people in, open the portal in a private window: it has to ask who you are. Then try with an ordinary account from the group: it has to let you in. And with one that is not in the group: it has to say no. Do not try with a Global Administrator, because Entra ID lets them in anyway.

The first deployment creates the web app a moment before it locks its door. There is nothing in it yet. Publishing an application is not solved here: the publishing site refuses everybody, and somebody will have to open it to one address for a moment. Do it afterwards, never in the same step.
