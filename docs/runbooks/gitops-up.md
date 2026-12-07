# Runbook: GitOps up

**When:** after `make cluster-up` (start of day), after `make gitops-down`, or to apply a new bootstrap pin (for
example an operator upgrade). Safe to re-run: it changes nothing that is already as it should be.
**Layer:** GitOps ([ADR-0020](../adr/0020-gitops-bootstrap.md)), not Terraform. Needs the cluster from `40-cluster`.

It installs the pinned OpenShift GitOps operator, configures the default Argo CD instance (OpenShift login only, no
local admin), empties the `default` project, creates the `platform-root` and `platform` projects and the root
application `<cluster>-root`, and waits until the root application is `Synced` and `Healthy`.

## Steps

1. Load your environment and log in to AWS ([Logging in](../getting-started/workstation-setup.md#logging-in)):
   `set -a; . ~/.config/idp-rosa/env; set +a`. The cluster must be up: `make status`.
2. Check the pin: `bootstrap.revision` in `config/<env>/gitops.yaml` is the `idp-gitops` commit to apply.
3. `make gitops-up` (sandbox) or `make gitops-up ENV=<env>`. Takes a few minutes. It prints the Argo CD URL at the end.

Takes about 1.5 minutes on a fresh `sandbox` cluster, and about the same after `make gitops-down`, when Argo CD
adopts what is still running.

## Verify

1. `make gitops-status`: the operator shows the pinned version as installed, the instance is `Available`, and every
   Application is `Synced` / `Healthy` with no finalizers.
2. Open the Argo CD URL and log in with OpenShift. The local `admin` login is disabled.
3. On the cluster, `idp-system/cluster-info` exists: the root application deployed it from git.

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
