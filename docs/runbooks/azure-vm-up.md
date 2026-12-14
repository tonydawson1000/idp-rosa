# Azure VM golden path up

Create or update the Azure side of the virtual machine golden path: the managed identity Crossplane's Azure VM
providers sign in as, its role and the Azure Policy guardrails
([ADR-0027](../adr/0027-azure-virtual-machines-through-a-crossplane-golden-path.md)). The API itself (what a VM
request becomes) is in the `idp-gitops` repository.

## When / Stack(s)

- **When:** once per environment, after stacks 30 and 35 exist; again when `config/<env>/azure-vm.yaml` changes
  sizes, images or disk limits (the policy lists them).
- **Stack:** `37-azure-vm` (persistent; not part of `make foundation-up` or the daily cycle).

VMs themselves are not part of the cluster: `make cluster-down` and `make sandbox-down` leave them, until their request
is deleted in `idp-gitops`. Each VM shuts down (deallocates) every evening at the configured time; its disk and key
vault remain until the request is deleted. `make cost-check` lists VMs with their power state, unattached disks and
soft-deleted vaults.

## Steps

1. Load the environment file, sign in to AWS (for the state bucket) and to Azure
   ([Logging in](../getting-started/workstation-setup.md#logging-in)):

    ```bash
    az login
    az account show --subscription "$ARM_SUBSCRIPTION_ID" --query name -o tsv   # must print the subscription_name
    ```

2. Plan, read the summary, then apply:

    ```bash
    make plan STACK=37-azure-vm
    make apply STACK=37-azure-vm
    ```

    The first apply creates the VM resource group, the managed identity, four federated credentials (one after
    another: Azure refuses concurrent writes), the two custom roles and their assignments (the VM group; key vault
    names at subscription level), and the policy definition and its assignment on the VM group. Azure can take a few
    minutes to apply a new policy.

3. On the next `make gitops-up` (or `make sandbox-up`), once the Azure VM golden path is in `idp-gitops`, the
   cluster gets the `vm` provider configuration (the identity's client ID) and the `idp-azure-vm` environment
   configuration (sizes, images, disk, network, shutdown and the secret reader).

## Updating the image

AlmaLinux publishes new images regularly. Find the newest version, change `images` in `config/<env>/azure-vm.yaml`,
and run `make gitops-up`. Apply this stack only if the publisher or offer changed. Existing VMs keep their image.

```bash
az vm image list --location uksouth --publisher almalinux --offer almalinux-arm --sku 10-arm64-gen2 --all \
  --query "[-1].version" -o tsv
```

## Verify

```bash
az identity show -g idp-sandbox-platform-identity -n idp-sandbox-crossplane-azure-vm --query name -o tsv
az identity federated-credential list -g idp-sandbox-platform-identity \
  --identity-name idp-sandbox-crossplane-azure-vm --query "[].subject" -o tsv   # the four provider service accounts
az group show -n idp-sandbox-platform-vms --query name -o tsv
az policy assignment list -g idp-sandbox-platform-vms --query "[?name=='idp-sandbox-crossplane-azure-vm-guardrails'].name" -o tsv
```

## If it fails

| Symptom | Cause | Action |
|---|---|---|
| `Unable to find remote state` for 30-cluster-iam | Stack 30 not applied | [Foundation up](foundation-up.md) |
| `Resource group ... not found` | Stack 35 not applied | [Azure identity up](azure-identity-up.md) |
| `subscription ... is not 'mlz-idp-sandbox'` | `ARM_SUBSCRIPTION_ID` points elsewhere | Fix your environment file |
| A VM request is `Synced=False` with `RequestDisallowedByPolicy` | The request asks for a size, image, disk or network shape the policy refuses | Fix the request, or change `config/<env>/azure-vm.yaml` and apply this stack |
| `ScopeLocked` on apply or destroy | Stack 35's lock on the identity group | Remove and restore the lock as above |
| A VM runs but its key vault has no `admin` secret | First boot failed (it can reach only its key vault) | Read its boot log in the serial console; fix the template in `idp-gitops`, then delete and re-add the request |

The identity and its federated credentials sit in stack 35's identity group, which has a `CanNotDelete` lock. Changing
a credential's name or subject (it is replaced) or destroying this stack fails on that lock: remove the lock
(`az lock delete -g idp-sandbox-platform-identity -n idp-protect-crossplane-identity`), apply, then re-apply stack 35
to restore it.

Destroying the stack (`CONFIRM_FOUNDATION_DESTROY=yes`) removes the VM group with everything in it, the identity and
the guardrails. Delete the VM requests first.
