# 0025 Reach Azure through Crossplane with workload identity federation, starting with resource groups

- **Status:** Accepted; stack 35 merged into 110-crossplane-azure by [0030](0030-number-stacks-in-bands-and-give-crossplane-one-stack-per-cloud.md)
- **Date:** 2026-12-09
- **Deciders:** platform engineering

## Context and problem statement

The S3 golden path ([ADR-0022](0022-crossplane-install-provider-and-aws-identity.md)) proves that a merged pull
request becomes a cloud resource. The platform is meant to be cloud-neutral, so the next proof is a second cloud
through the same path: git, Argo CD, Crossplane. The simplest useful Azure resource is a resource group: free, and
the container every later Azure request needs. This ADR decides how Crossplane signs in to Azure, what it may do,
where that setup lives, and which subscription it uses.

## Decision drivers

- Same rule as AWS: no stored secrets; short-lived tokens bound to one service account
- Least privilege, with the limits enforced by Azure and by the cluster, not by review alone
- No rights in the company directory (work tenants lock those down); rights on one subscription only
- Free to run; nothing that touches the subscription's other resources
- `make gitops-up` stays independent of Terraform state, as for AWS ([ADR-0023](0023-argocd-aggregated-rights-admission-guardrail-and-derived-role-arn.md))

## Considered options

| Question | Chosen | Rejected |
|---|---|---|
| Sign-in | Managed identity with a federated credential trusting our cluster's OIDC issuer | App registration with a client secret; app registration with federation |
| Where the Azure setup lives | New persistent stack `35-azure-identity` in this repo | A separate Azure repo; inside stack 30 |
| Subscription | The work Visual Studio subscription, renamed `mlz-idp-sandbox` (monthly credit, Owner rights) | A personal subscription (fallback) |
| Region | `uksouth` only | `uksouth` + `ukwest`; `westeurope` |
| Limits on the identity | Layered: resource-group-only role, Azure Policy, cluster admission policy | Plus delete locks on other groups; a dedicated subscription |
| IDs for `gitops-up` | Derived and checked with the Azure CLI | All IDs in the environment file; Terraform outputs |

## Decision outcome

**Sign-in: workload identity federation to a user-assigned managed identity.** Stack 35 creates the identity and one
federated credential: issuer = stack 30's managed OIDC config (kept across rebuilds), subject =
`system:serviceaccount:crossplane-system:crossplane-provider-azure`, audience `api://AzureADTokenExchange`. The
provider (`provider-upjet-azure`, credential source `OIDCTokenFile`) reads a projected service account token with that
audience and exchanges it for a short-lived Azure token. No secret exists anywhere. A managed identity is an Azure
resource, so creating it needs rights on the subscription only, none in the directory (checked on 2026-12-09 with a
create-and-delete test: identity, federated credential, custom role, policy and role assignment all allowed).

**Stack `35-azure-identity`, persistent, applied on its own.** It reads stack 30's issuer through remote state, keeps its
state in the same state bucket, and is guarded against destroy like stacks 10–30. It is not part of
`make foundation-up`, so AWS work never needs an Azure sign-in. The subscription comes from `ARM_SUBSCRIPTION_ID` in the
private environment file; a config guard refuses any subscription whose name isn't `subscription_name` in
`config/<env>/azure.yaml`, so the company's other subscription can't be used by mistake.

**What the identity may do.**

| Layer | Limit |
|---|---|
| Azure role (custom, subscription scope) | Resource groups only: read, create, change (including their tags), delete; read-only listing of what a group holds. No tags API, nothing inside a group, no rights over roles, policies or locks |
| Azure Policy (custom, subscription scope, on groups tagged `idp:managed-by=crossplane` **or** named `<group_prefix>-*`) | Deny creating or changing such a group unless it is in `uksouth`, named `<group_prefix>-*`, tagged `idp:managed-by=crossplane` and carries every required tag with a value. Deny never applies to delete |
| Delete lock on the identity's own group | The identity can't delete itself; it has no right to remove locks |
| Cluster admission policy (idp-gitops bootstrap) | An Azure resource group request must name a group under `<group_prefix>-`, so a git request can never adopt or delete another group |
| Token | One service account in one cluster; short-lived |

Azure can't limit resource-group rights by name. **Residual risk:** someone holding a stolen provider token could, until
the token expires, delete any other group in the subscription **with everything inside it** (five exist today), list
what every group holds, or create untagged groups outside the prefix. The federated credential trusts any cluster using
stack 30's OIDC config, and anyone there who can run a pod or request a token as the provider's service account: stack
30's OIDC config stays dedicated to this cluster, and the idp-gitops follow-up limits who can do that in
`crossplane-system`. The subscription is renamed `mlz-idp-sandbox` (from its Visual Studio default name), so the
config guard can tell it apart from any other subscription. Accepted for the
sandbox: delete locks would also block the owner's own `terraform destroy` on those groups. Revisit before a shared or
production subscription: a subscription dedicated to the platform removes the risk.

**`gitops-up` derives the IDs.** It reads the subscription from `ARM_SUBSCRIPTION_ID`, checks its name, takes the tenant
from it, looks up the identity's client ID by name (read-only), and checks that the identity's federated credential
trusts exactly the configured issuer and subject before it fills them into the provider's configuration. It never
prints them.

### Consequences

- Good: a second cloud through the same golden path, with no new tool and no secret.
- Good: free: resource groups, managed identities, role and policy objects have no charge, and no paid Policy feature
  (machine configuration, Defender plans) is used. Azure tags filter Cost Management directly; unlike AWS
  ([ADR-0024](0024-account-guardrails-and-bucket-cost-visibility.md)) there is no activation step.
- Good: nothing in the subscription outside Crossplane's groups is governed or changed.
- Good: the identity can't create anything but groups, so a group costs nothing until a later API allows resources.
- Bad: the residual risk above, while the subscription is shared.
- Bad: `gitops-up` and stack 35 need an Azure CLI sign-in; `az login` is one more daily step when it expires.
- Bad: this repo, named for ROSA, now holds an Azure stack.
- Bad: the work subscription belongs to one person's Visual Studio benefit: a second maintainer needs their own, or a
  shared subscription.

## Pros and cons of the options

### Sign-in

- Managed identity + federation: no secret; subscription rights only. Needs the cluster's issuer to be public (it is).
- App registration + secret: the pattern most examples use; a long-lived secret to store and rotate. Rejected.
- App registration + federation: no secret, but needs directory rights that work tenants usually restrict.

### Where the setup lives

- Stack 35: the same guards, state, config and review flow; one place for foundations.
- Separate repo: cleaner per cloud; duplicates scripts, hooks and docs for five resources.
- Inside stack 30: fewest files; mixes two clouds' credentials in one state and one apply.

### Limits

- Layered: free, no change to other resources; leaves the residual risk.
- Plus delete locks: closes it; blocks the owner's own deletes; each new group needs a lock.
- Dedicated subscription: cleanest; not available today without cost.

### IDs for gitops-up

- Derive and check: catches a recreated identity or a changed trust before the provider fails.
- Environment file: simplest; a stale client ID only shows as a provider error.
- Terraform outputs: exact; needs state access and `terraform init` on every run (rejected for AWS in ADR-0023).

## More information

- Microsoft: [Workload identity federation](https://learn.microsoft.com/entra/workload-id/workload-identity-federation),
  [Azure Policy definition structure](https://learn.microsoft.com/azure/governance/policy/concepts/definition-structure-basics).
- Crossplane: [provider-upjet-azure](https://github.com/crossplane-contrib/provider-upjet-azure) (namespaced
  `ResourceGroup`, `ClusterProviderConfig` with `OIDCTokenFile`).
- Follow-ups: the cluster side (provider, runtime configuration, project rights, admission rule, smoke-test group) in
  idp-gitops; `gitops-up` phase 3 for Azure; a golden-path group API with the bucket API; the cost check listing
  Crossplane groups.
