# AWS account prerequisites

One-off steps that prepare an AWS account for ROSA HCP **before** any Terraform runs. In the current
account these were done with Red Hat Black Belts using the ROSA CLI. They are written down here so a
new account can be prepared without that help.

!!! warning "Review against the Black Belt notes"
    This page was drafted from Red Hat and AWS documentation plus read-only inspection of the existing
    account. Items marked **(confirm)** could not be observed directly. Check them against what the Black
    Belts did, then remove the marker.

Most steps can't be done in Terraform. They involve AWS Marketplace subscription and Red Hat account
linking, which have no stable Terraform support, and quota requests, which AWS approves by hand.

## 1. Tools on the workstation

Install the toolchain for macOS, Linux or Windows (WSL2) by following [Workstation setup](workstation-setup.md).
All commands on this page are bash. On Windows, run them in the WSL Ubuntu terminal.

## 2. AWS account readiness

1. **Use a dedicated account if you can.** If the account is in AWS Organizations, make sure no SCP
   blocks the actions ROSA needs. **(confirm)** whether SCPs apply to this account.
2. **Elastic Load Balancing service-linked role** must exist:

    ```bash
    aws iam get-role --role-name AWSServiceRoleForElasticLoadBalancing \
      || aws iam create-service-linked-role --aws-service-name elasticloadbalancing.amazonaws.com
    ```

3. **Enable ROSA in the AWS console**: open the *Red Hat OpenShift Service on AWS* console, choose
   *Get started*, and enable the service. This subscribes the account through AWS Marketplace, which
   is how ROSA service fees are billed. **(confirm)** which billing account was chosen.

## 3. Link the AWS account to Red Hat

1. From the ROSA console's *Get started* page, continue to Red Hat and sign in with the organisation's
   Red Hat account. This associates the AWS account (and its billing) with the Red Hat organisation.
2. Log the CLI in as yourself (not the service account: linking needs a human Red Hat user) and confirm the link:

    ```bash
    rosa login --use-auth-code   # WSL / no local browser: rosa login --use-device-code
    rosa whoami                  # shows the Red Hat org and the linked AWS account
    rosa list ocm-roles          # OCM role links the AWS account to the Red Hat org
    rosa list user-roles         # user role links your Red Hat user to the AWS account
    ```

3. If the OCM role or user role is missing, create and link them
   (`rosa create ocm-role`, `rosa create user-role`). **(confirm)** whether the Black Belts created
   an admin or a basic OCM role.

## 4. Service quotas (per region!)

ROSA needs far more EC2 vCPU quota than a new account's default. The existing account had
**Running On-Demand Standard (A, C, D, H, I, M, R, T, Z) instances** raised from 5 to 100.

!!! important
    Quotas are **per region**. If the existing cluster's quota was raised in a different region,
    `eu-west-2` may still be at the default.

```bash
# Current vCPU quota for standard on-demand instances in eu-west-2
aws service-quotas get-service-quota --region eu-west-2 \
  --service-code ec2 --quota-code L-1216C47A --query 'Quota.Value'

# ROSA's own check of every quota it needs
rosa verify quota --region eu-west-2
```

Request increases with `aws service-quotas request-service-quota-increase` or from the Service Quotas
console. **(confirm)** whether any other quotas were raised (for example EBS storage, Elastic IPs or VPCs).

## 5. Confirm HCP is available in the region

```bash
rosa list regions --hosted-cp | grep eu-west-2
rosa list versions --hosted-cp | head
```

## 6. Red Hat service account for Terraform

The RHCS Terraform provider authenticates with a **Red Hat service account** (client id + secret).
Personal offline tokens are not used.

1. In the Red Hat Hybrid Cloud Console, open *Identity & Access Management → Service Accounts*
   and create one, for example `idp-rosa-terraform`.
2. Give it permission to manage OpenShift clusters: add it to a *User Access* group with an OCM
   role that permits cluster creation **(confirm the exact role name used in your org)**.
3. Store the client id and secret in your password manager. Never commit them. Export them before
   running stacks 010, 030 or 500:

    ```bash
    export RHCS_CLIENT_ID=...
    export RHCS_CLIENT_SECRET=...
    ```

## 7. Final check

```bash
export AWS_PROFILE=<profile for this account>
make preflight
```

When preflight passes, continue with [First deployment](first-deployment.md).
