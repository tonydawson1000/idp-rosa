# Crossplane Azure up

Create or update everything Crossplane needs to reach Azure, in one stack
([ADR-0030](../adr/0030-number-stacks-in-bands-and-give-crossplane-one-stack-per-cloud.md)):

- **The resource group golden path:** a managed identity that trusts the cluster's OIDC issuer, its
  resource-group-only role, and the Azure Policy guardrail
  ([ADR-0025](../adr/0025-azure-resource-groups-through-crossplane-with-workload-identity.md)).
- **The virtual machine golden path:** the managed identity the four Azure VM providers sign in as, the resource group
  every VM lives in, its roles and the Azure Policy guardrails
  ([ADR-0027](../adr/0027-azure-virtual-machines-through-a-crossplane-golden-path.md)). The API itself (what a VM
  request becomes) is in the `idp-gitops` repository.

Both identities live in one identity resource group with a `CanNotDelete` lock, so neither identity can delete itself.
The lock depends on everything in the group: Terraform creates it last and removes it first, so applies and destroys
need no manual step.

## When / Stack(s)

- **When:** once per environment, after stack 030 exists; again when `config/<env>/azure.yaml` changes, or when
  `config/<env>/azure-vm.yaml` changes sizes, images or disk limits (the policy lists them).
- **Stack:** `110-crossplane-azure` (persistent; not part of `make foundation-up` or the daily cycle).

VMs themselves are not part of the cluster: `make cluster-down` and `make sandbox-down` leave them, until their request
is deleted in `idp-gitops`. Each VM shuts down (deallocates) every evening at the configured time; its disk and key
vault remain until the request is deleted. `make cost-check` lists VMs with their power state, unattached disks and
soft-deleted vaults.

## Steps

1. Install the Azure CLI if `az version` fails: see [Workstation setup](../getting-started/workstation-setup.md#tools).
2. Sign in, and check the subscription is listed:

    ```bash
    az login                        # in WSL: az login --use-device-code
    az account list --query '[].name' -o tsv
    ```

3. Add the subscription to your private environment file (never to git), then load it. Sign in to AWS too: the
   stack's state is in the state bucket ([Logging in](../getting-started/workstation-setup.md#logging-in)).

    ```bash
    echo "export ARM_SUBSCRIPTION_ID=<subscription id>" >> ~/.config/idp-rosa/env
    set -a; . ~/.config/idp-rosa/env; set +a
    az account show --subscription "$ARM_SUBSCRIPTION_ID" --query name -o tsv   # must print the subscription_name
    ```

4. Plan, read the summary, then apply:

    ```bash
    make plan STACK=110-crossplane-azure ENV=sandbox
    make apply STACK=110-crossplane-azure ENV=sandbox
    ```

    The first apply creates the identity group, both identities and their federated credentials (one after another:
    Azure refuses concurrent writes), then the lock; the VM resource group; the custom roles and their assignments;
    and both policy definitions with their assignments. Azure can take a few minutes to apply a new policy.

5. On the next `make gitops-up` (or `make sandbox-up`), the cluster gets the Azure provider configurations (`default`
   and `vm`, with the identities' client IDs) and the `idp-azure-vm` environment configuration (sizes, images, disk,
   network, shutdown and the secret reader).

## Updating the VM image

AlmaLinux publishes new images regularly. Find the newest version, change `images` in `config/<env>/azure-vm.yaml`,
and run `make gitops-up`. Apply this stack only if the publisher or offer changed. Existing VMs keep their image.

```bash
az vm image list --location uksouth --publisher almalinux --offer almalinux-arm --sku 10-arm64-gen2 --all \
  --query "[-1].version" -o tsv
```

## Verify

```bash
az lock list -g <identity.resource_group> --query '[].name' -o tsv          # idp-protect-crossplane-identity
az identity federated-credential list -g <identity.resource_group> --identity-name <identity.name> \
  --query '[].{subject:subject,audiences:audiences}' -o table
az identity federated-credential list -g <identity.resource_group> --identity-name <vm identity.name> \
  --query "[].subject" -o tsv                                                 # the four VM provider service accounts
az group show -n <vm resource_group> --query name -o tsv
```

The resource group identity's subject is `system:serviceaccount:crossplane-system:crossplane-provider-azure`, and
every audience is `api://AzureADTokenExchange`.

## If it fails

| Symptom | Cause | Action |
|---|---|---|
| `ARM_SUBSCRIPTION_ID must be set` | Not in the environment | Step 3 |
| `signs in with the Azure CLI: run 'az login' first` | No or expired Azure sign-in | `az login` |
| `The Azure subscription selected by ARM_SUBSCRIPTION_ID is not ...` | The ID points at another subscription | Fix `ARM_SUBSCRIPTION_ID` |
| `Unable to find remote state` for 030-cluster-iam | Stack 030 not applied | [Foundation up](foundation-up.md) |
| `AuthorizationFailed` on a role, policy or lock | Not Owner (or User Access Administrator and Resource Policy Contributor) on the subscription | Ask the subscription's admin, or use another subscription |
| `ScopeLocked` on apply or destroy | Something in the identity group isn't in the lock's `depends_on` | Add it to `depends_on` in `identity.tf`; `make validate` checks every lock has one |
| A VM request is `Synced=False` with `RequestDisallowedByPolicy` | The request asks for a size, image, disk or network shape the policy refuses | Fix the request, or change `config/<env>/azure-vm.yaml` and apply this stack |
| A VM runs but its key vault has no `admin` secret | First boot failed (it can reach only its key vault) | Read its boot log in the serial console; fix the template in `idp-gitops`, then delete and re-add the request |

Destroying the stack (`CONFIRM_FOUNDATION_DESTROY=yes`) removes both identities, their roles and the guardrails, and the
VM group with everything in it: Crossplane can no longer reach Azure, and existing groups are no longer guarded. Delete
the VM requests first. Resource groups Crossplane created through the resource group golden path are not deleted.
