# Runbook: break-glass access

Use when the normal login (htpasswd `cluster-admin` from Secrets Manager) doesn't work.

1. **Secret missing or wrong**: re-run `make cluster-up`. Terraform re-creates the secret version from state.
2. **htpasswd IdP not yet ready**: wait 5 minutes after the cluster turns `ready` and retry.
3. **Need access with Terraform broken**: create a temporary admin with the ROSA CLI (out-of-band; record it):

    ```bash
    rosa create admin --cluster idp-sandbox      # prints a one-off login command
    # ...when finished:
    rosa delete admin --cluster idp-sandbox
    ```

4. **OCM / Red Hat side issue**: `rosa describe cluster -c idp-sandbox` and `rosa logs install -c idp-sandbox`,
   then open a support case.

Any out-of-band change must be reversed, or brought into Terraform, before the next `make cluster-up`.
