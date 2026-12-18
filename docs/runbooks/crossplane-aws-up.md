# Crossplane AWS up

Create or update every IAM role Crossplane's AWS providers assume, in one stack
([ADR-0030](../adr/0030-number-stacks-in-bands-and-give-crossplane-one-stack-per-cloud.md)):

- **The bucket golden path:** the S3 provider's role, limited to buckets under the configured prefix
  ([ADR-0022](../adr/0022-crossplane-install-provider-and-aws-identity.md)). Created only if
  `config/<env>/crossplane.yaml` exists.
- **The virtual machine golden path:** the EC2 and Secrets Manager provider roles, and the role every VM runs as
  ([ADR-0026](../adr/0026-aws-virtual-machines-through-a-crossplane-golden-path.md)). The API itself (what a VM
  request becomes) is in the `idp-gitops` repository.

Every role trusts exactly one provider service account, through stack 030's OIDC provider, and has a permission
boundary.

## When / Stack(s)

- **When:** once per environment, after stacks 020 and 030 exist; again when `config/<env>/crossplane.yaml` or
  `config/<env>/aws-vm.yaml` changes (a new bucket prefix, size, image or disk limit).
- **Stack:** `100-crossplane-aws` (persistent; not part of `make foundation-up` or the daily cycle).

VMs themselves are not part of the cluster: `make cluster-down` and `make sandbox-down` leave them running, and billing,
until their request is deleted in `idp-gitops`. `make cost-check` lists them with their `ttl`.

## Steps

1. Load the environment file and sign in to AWS ([Logging in](../getting-started/workstation-setup.md#logging-in)).
2. Plan, read the summary, then apply:

    ```bash
    make plan STACK=100-crossplane-aws
    make apply STACK=100-crossplane-aws
    ```

    The first apply creates three provider roles (S3, EC2, Secrets Manager) with their permission boundaries, the VM
    role and its instance profile. Check that each provider role's trust names exactly
    `system:serviceaccount:crossplane-system:<its service account>`.

3. On the next `make gitops-up` (or `make sandbox-up`), once the VM golden path is in `idp-gitops`, the providers get
   their role ARNs and the cluster gets the `idp-aws-vm` environment configuration (VPC, private subnets, instance
   profile, and the sizes, images and disk limits from `config/<env>/aws-vm.yaml`).

## Updating the VM image

AlmaLinux publishes new images regularly. To move to a newer one, look it up, change `images` in
`config/<env>/aws-vm.yaml`, apply this stack (IAM allows only the listed AMIs), then run `make gitops-up` so the
template sees it. Existing VMs keep their image; new requests get the new one.

```bash
# Newest AlmaLinux 10 arm64 image without a marketplace product code; the last column is its publisher account
aws ec2 describe-images --region eu-west-2 \
  --filters 'Name=name,Values=AlmaLinux OS 10*' 'Name=architecture,Values=arm64' \
  --query 'sort_by(Images[?ProductCodes==null], &CreationDate)[-1].[ImageId,Name,OwnerId]' --output text
```

Check the publisher account matches the one on the AlmaLinux project's AWS page before using the image.

## Verify

```bash
aws iam get-role --role-name idp-sandbox-crossplane-aws --query Role.RoleName --output text   # S3 provider
aws iam get-role --role-name idp-sandbox-crossplane-aws-ec2 --query Role.RoleName --output text
aws iam get-role --role-name idp-sandbox-crossplane-aws-secrets --query Role.RoleName --output text
aws iam get-instance-profile --instance-profile-name idp-sandbox-vm --query InstanceProfile.Roles[0].RoleName --output text
```

## If it fails

| Symptom | Cause | Action |
|---|---|---|
| `Unable to find remote state` for 020-network or 030-cluster-iam | Lower stacks not applied | [Foundation up](foundation-up.md) |
| `secret_prefix must be idp/<env>/vm` | Config edited | Fix `config/<env>/aws-vm.yaml` |
| `bucket_prefix must match ...` | The bucket prefix is malformed or overlaps the state bucket's | Fix `config/<env>/crossplane.yaml` |
| A VM request is `Synced=False` with `UnauthorizedOperation` | The request asks for something IAM doesn't allow (size, image, disk, subnet) | Fix the request, or change `config/<env>/aws-vm.yaml` and apply this stack |
| The VM runs but its admin secret stays empty | First boot failed. Its log is `/var/log/idp-first-boot.log` on the VM (read it in a Session Manager shell); the console output shows `Failed to run module scripts_user` | Fix the template in `idp-gitops`, then delete and re-add the request: the script runs once per VM |
| gitops-up warns that a request is blocked, and the request fails with the same reason | After a rebuild, only some of the request's AWS resources were found, more than one of a kind, or they don't link up (ADR-0028). Nothing is created for it, so no second VM | Look at the resources tagged `idp:request=<namespace>.<name>` in the console. Delete the strays (or the whole old VM, if you don't need it), then run `make gitops-up` again |
| After a rebuild a VM request fails on name clashes (`InvalidGroup.Duplicate`, secret already exists) and gitops-up found 0 VMs to adopt | The old VM's resources lack the `idp:cluster` tag: they were made before ADR-0028 | Tag its instance, security group, egress rule and admin secret with `idp:cluster=<cluster name>`, then run `make gitops-up` again |
| Deleting a request hangs, the instance shows `UnauthorizedOperation` on `TerminateInstances` or `StopInstances` | Someone changed or removed the VM's instance profile outside the platform: the provider may only manage instances that run as the VM profile ([ADR-0028](../adr/0028-adopt-aws-vms-after-a-rebuild-by-tag-lookup-at-gitops-up.md)) | Check the instance by hand. If it is the platform's VM, put the VM profile back (or terminate it in the console), and the delete completes |

Destroying the stack (`CONFIRM_FOUNDATION_DESTROY=yes`) removes the roles: Crossplane can no longer create or delete
buckets or VMs, and running VMs lose Session Manager and their secret write. Delete the requests first.
