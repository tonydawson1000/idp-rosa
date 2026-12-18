# Runbook: GitOps up

**When:** after `make cluster-up` (start of day), after `make gitops-down`, or to apply a new bootstrap pin (for
example an operator upgrade). Safe to re-run: it changes nothing that is already as it should be.
**Layer:** GitOps ([ADR-0020](../adr/0020-gitops-bootstrap.md)), not Terraform. Needs the cluster from `500-cluster`.

It applies the bootstrap from `idp-gitops` at the pinned commit, in up to six phases:

1. Installs the pinned OpenShift GitOps operator.
2. Configures the default Argo CD instance (OpenShift login only, no local admin), gives its controller only the
   rights listed in the bootstrap, adds the admission policy that guards them
   ([ADR-0023](../adr/0023-argocd-aggregated-rights-admission-guardrail-and-derived-role-arn.md)), empties the
   `default` project, creates the locked-down projects and the root application `<cluster>-root`. It refuses a
   bootstrap whose roles grant wildcards, impersonation, or `escalate`/`bind` without naming the roles.
3. When Crossplane is in git: waits for Crossplane's kinds, then applies Crossplane's runtime configuration. The S3
   provider's carries the AWS role: the script builds its ARN from the account you're logged in to and
   `config/<env>/crossplane.yaml`, checks that the role exists and trusts exactly the provider's service account,
   and never prints it. Once the AWS VM golden path is in git
   ([ADR-0026](../adr/0026-aws-virtual-machines-through-a-crossplane-golden-path.md)), the EC2 and Secrets Manager
   providers get their roles the same way, from `config/<env>/aws-vm.yaml` (stack `100-crossplane-aws` must be applied).
4. When the Azure provider is in git ([ADR-0025](../adr/0025-azure-resource-groups-through-crossplane-with-workload-identity.md)):
   waits for the Azure provider family's kinds, then applies the Azure provider's sign-in. It reads the subscription
   from `ARM_SUBSCRIPTION_ID`, checks its name against `config/<env>/azure.yaml`, looks up the tenant and the managed
   identity's client ID, checks the identity trusts exactly this cluster's issuer and the provider's service account,
   and never prints an ID. Needs an Azure sign-in (`az login`). With the Azure VM golden path
   ([ADR-0027](../adr/0027-azure-virtual-machines-through-a-crossplane-golden-path.md)) it also applies the `vm`
   sign-in, after checking the VM identity trusts exactly the four VM providers' service accounts.
5. With the AWS VM golden path: applies the `idp-aws-vm` EnvironmentConfig. The VPC and private subnets are looked up
   by tag and the VM instance profile by name; the sizes, images and disk limits come from `config/<env>/aws-vm.yaml`.
   It also looks up the VMs this cluster made before a rebuild, by tag and exact name, so Crossplane adopts them
   instead of making a second VM ([ADR-0028](../adr/0028-adopt-aws-vms-after-a-rebuild-by-tag-lookup-at-gitops-up.md)).
   It prints how many it found and warns about any request it blocked. IDs are never printed.
6. With the Azure VM golden path: applies the `idp-azure-vm` EnvironmentConfig: the tenant and the subscription (so the
   template can give every part of a VM its full Azure ID and a rebuild adopts it), the signed-in Azure user
   as the VM password reader, and the sizes, images, disk, network, shutdown and placeholder key from
   `config/<env>/azure-vm.yaml`. Needs a user sign-in (`az login` as yourself, not a service principal).
7. When Crossplane is in git: applies the `idp-platform` EnvironmentConfig that the team request APIs read
   ([ADR-0029](../adr/0029-request-every-golden-path-resource-through-a-team-request-api.md)): the environment,
   cluster and AWS region, the bucket name prefix from `config/<env>/crossplane.yaml` and, when Azure is configured,
   the Azure region and resource group name prefix from `config/<env>/azure.yaml`. No lookups and no IDs.

It then waits until the root application is `Synced` and `Healthy`, and checks that the Argo CD controller holds no
RBAC escalation, operator, cluster-configuration or user rights.

## Steps

1. Load your environment and log in to AWS ([Logging in](../getting-started/workstation-setup.md#logging-in)):
   `set -a; . ~/.config/idp-rosa/env; set +a`. The cluster must be up: `make status`. If the Azure provider is in
   git, check your Azure sign-in too: `az account show` (else `az login`).
2. Check the pin: `bootstrap.revision` in `config/<env>/gitops.yaml` is the `idp-gitops` commit to apply.
3. `make gitops-up` (sandbox) or `make gitops-up ENV=<env>`. Takes a few minutes. It prints the Argo CD URL at the end.
   The URL changes with every cluster rebuild (it contains the cluster's domain): take it from this output or from
   `make gitops-status`.

Takes about 1.5 minutes on a fresh `sandbox` cluster, and about the same after `make gitops-down`, when Argo CD
adopts what is still running.

## Verify

1. `make gitops-status`: the operator shows the pinned version as installed, the instance is `Available`, and every
   Application is `Synced` / `Healthy` with no finalizers.
2. Open the Argo CD URL and log in with OpenShift. The local `admin` login is disabled.
3. On the cluster, `idp-system/cluster-info` exists: the root application deployed it from git.
4. The guardrail refuses what it should, for example (expect `denied ... Argo CD may not bind cluster-admin`):

    ```bash
    oc create clusterrolebinding guardrail-test --clusterrole=cluster-admin --group=nobody --dry-run=server \
      --as=system:serviceaccount:openshift-gitops:openshift-gitops-argocd-application-controller
    ```

## Upgrading the operator

Upgrades go through review and are tested on `sandbox` before any other environment.

1. In `idp-gitops`, change `channel` and `startingCSV` in `bootstrap/<cluster>/operator/subscription.yaml` (pull request).
2. In this repository, move `bootstrap.revision` in `config/<env>/gitops.yaml` to the merged commit (pull request).
3. On `sandbox`: `make gitops-down CONFIRM_GITOPS_DOWN=yes`, then `make gitops-up`, and check the platform still works.
   `gitops-up` refuses to change an installed operator in place.
4. Repeat for the next environment.

## If it fails

| Symptom | Likely cause | Action |
|---|---|---|
| `can't read the admin secret` | Cluster not up, or AWS login expired | `make status`; `aws sso login` |
| `login not accepted yet` repeats, then fails | The identity provider isn't ready after cluster-up | Wait a few minutes and re-run |
| `bootstrap.revision ... must be a full commit SHA` | Pin unset or not a SHA | Set the 40-character SHA of the `idp-gitops` commit |
| `operator X is installed but Y is pinned` | The pin moved while an older version is installed | Follow [Upgrading the operator](#upgrading-the-operator) |
| Timed out waiting for an InstallPlan | Catalog slow, or the pinned version isn't in the channel | `oc get packagemanifest openshift-gitops-operator -n openshift-marketplace` and check the channel lists the version |
| `... is not on main of ...` | The pin points at a commit that isn't merged | Pin a commit on `main`. To test a branch: `GITOPS_REVISION=<sha> ALLOW_UNMERGED=yes make gitops-up` |
| `... contains kind 'X'; this phase may only contain ...` | A bootstrap folder has an unexpected kind | Move it into `clusters/<cluster>/` as a component, or review why the bootstrap needs it |
| `the 'default' project isn't empty` | Something restored the built-in project | Check `oc get appproject default -n openshift-gitops -o yaml`; re-run `make gitops-up` |
| `Applications must not have finalizers` | A manifest in `idp-gitops` adds `resources-finalizer` | Remove it in `idp-gitops` and re-run |
| Root application not `Synced` / `Healthy` | A manifest the `platform` project doesn't allow, or an invalid manifest | `make gitops-status`; open the application in Argo CD for the error |
| `the bootstrap grants Argo CD rights it must never have` | A role in `bootstrap/<cluster>/argocd/` uses `*`, `impersonate`, or `escalate`/`bind` without `resourceNames` | Narrow the role in `idp-gitops` (ADR-0023) |
| `can't parse the rendered RBAC` with `no matches for kind "AppProject"` | An older `gitops.sh` checked the whole bootstrap before the operator existed (fresh cluster) | Update the repo: the check now reads only the role documents |
| Crossplane resources show `AssumeRoleWithWebIdentity ... StatusCode: 403` | The provider's token audience or subject doesn't match the role's trust | Decode the token's claims in the provider pod (`iss`, `aud`, `sub`; never print the token). `aud` must be `sts.amazonaws.com` (set by `eks.amazonaws.com/audience` in the provider's runtime config; ROSA defaults to `openshift`) |
| `the Azure provider needs an Azure sign-in` / `ARM_SUBSCRIPTION_ID must be set` | No `az login`, or the subscription isn't in your environment file | `az login`; add `ARM_SUBSCRIPTION_ID` ([Crossplane Azure up](crossplane-azure-up.md)) |
| `managed identity ... not found` / `must have exactly one federated credential ...` | Stack `110-crossplane-azure` not applied, or its trust doesn't match this cluster | Apply or re-apply stack 110 ([Crossplane Azure up](crossplane-azure-up.md)) |
| `... must have exactly one federated credential per VM provider service account` | Stack `110-crossplane-azure` not applied, or `config/<env>/azure-vm.yaml` changed since | Apply stack 110 ([Azure VM golden path up](crossplane-azure-up.md)) |
| `can't look up the signed-in Azure user` | Signed in to Azure as a service principal, or no sign-in | `az login` as yourself |
| The Azure smoke-test group stays `Synced=False` with `AADSTS700211` or `AADSTS70021` | The token's issuer, subject or audience doesn't match the federated credential | Check the provider pod's projected token audience is `api://AzureADTokenExchange` and the service account is `crossplane-provider-azure`; never print the token |
| `IAM role ... not found` / `doesn't trust exactly ...` | Stack `100-crossplane-aws` not applied, or `crossplane.yaml` changed without applying it | `make plan STACK=100-crossplane-aws`, review, apply ([Crossplane AWS up](crossplane-aws-up.md)) |
| Timed out waiting for Crossplane's `DeploymentRuntimeConfig` kind | The `crossplane` application can't install the chart | Open the `crossplane` application in Argo CD; check the `platform-crossplane-install` project allows every kind it reports |
| `the Argo CD controller still holds rights it must not have` | The operator hasn't applied aggregated roles, or a role grants too much | `oc get clusterrole openshift-gitops-openshift-gitops-argocd-application-controller -o yaml` (expect an `aggregationRule` and no own rules); re-run |
| An application reports `denied` by `idp-argocd-rbac-guardrails` | It tried an RBAC change the guardrail refuses | Expected for anything that would widen Argo CD's rights; see ADR-0023 |
