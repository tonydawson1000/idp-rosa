# Azure identity up

Create or update the Azure side of Crossplane's Azure access: a managed identity that trusts the cluster's OIDC issuer,
its resource-group-only role, and the Azure Policy guardrail
([ADR-0025](../adr/0025-azure-resource-groups-through-crossplane-with-workload-identity.md)).

## When / Stack(s)

- **When:** once per environment, after stack 30 exists; again only when `config/<env>/azure.yaml` changes.
- **Stack:** `35-azure-identity` (persistent; not part of `make foundation-up` or the daily cycle).

## Steps

1. Install the Azure CLI if `az version` fails: on macOS `brew install azure-cli`; on Linux and WSL2 follow
   Microsoft's [install guide for Linux](https://learn.microsoft.com/cli/azure/install-azure-cli-linux).
2. Sign in, and check the subscription is listed:

    ```bash
    az login
    az account list --query '[].name' -o tsv
    ```

3. Add the subscription to your private environment file (never to git), then load it:

    ```bash
    echo "export ARM_SUBSCRIPTION_ID=<subscription id>" >> ~/.config/idp-rosa/env
    set -a; . ~/.config/idp-rosa/env; set +a
    ```

4. Plan, read the summary, then apply:

    ```bash
    make plan STACK=35-azure-identity ENV=sandbox
    make apply STACK=35-azure-identity ENV=sandbox
    ```

## Verify

```bash
az identity show -g <identity.resource_group> -n <identity.name> --query name -o tsv
az identity federated-credential list -g <identity.resource_group> --identity-name <identity.name> \
  --query '[].{subject:subject,audiences:audiences}' -o table
```

The subject is `system:serviceaccount:crossplane-system:crossplane-provider-azure`, the audience
`api://AzureADTokenExchange`.

## If it fails

| Symptom | Cause | Action |
|---|---|---|
| `ARM_SUBSCRIPTION_ID must be set` | Not in the environment | Step 3 |
| `signs in with the Azure CLI: run 'az login' first` | No or expired Azure sign-in | `az login` |
| `The Azure subscription selected by ARM_SUBSCRIPTION_ID is not ...` | The ID points at another subscription | Fix `ARM_SUBSCRIPTION_ID` |
| `AuthorizationFailed` on the role or policy | Not Owner (or User Access Administrator and Resource Policy Contributor) on the subscription | Ask the subscription's admin, or use another subscription |

Destroying the stack (`CONFIRM_FOUNDATION_DESTROY=yes`) removes the identity, its role and the policy: Crossplane can no
longer reach Azure, and existing groups are no longer guarded. Groups Crossplane created are not deleted.
