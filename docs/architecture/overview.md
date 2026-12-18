# Architecture overview

This page explains how the layers fit together. For the end state we are building towards (platform,
workloads and sandbox clusters) and what is done so far, see [Target state](target-state.md).

## Layers

The platform is split into independently-applied Terraform **stacks**, ordered by how often they change
([ADR-0004](../adr/0004-layered-stacks-and-state-split.md)) and numbered in bands
([ADR-0030](../adr/0030-number-stacks-in-bands-and-give-crossplane-one-stack-per-cloud.md)): 010-099 the ROSA
foundations (cluster security), 100-199 one stack per target environment the IDP deploys into (IDP-created resource
security), 200-499 reserved for platform services, 500-599 the daily clusters. Each stack has its own state file and
reads the outputs of the layers beneath it with `terraform_remote_state`; `make validate` checks those boundaries.

```text
 band / lifecycle            stack                  creates                                    state key
 ──────────────────────────  ─────────────────────  ─────────────────────────────────────────  ──────────────────────────────────────────
 500  clusters, daily        500-cluster            ROSA HCP cluster, default machine pool,    idp-rosa/<env>/500-cluster/...
                                                    htpasswd cluster-admin, admin secret
                                  │ reads 010, 020, 030 ▼
 200-499  platform services  (reserved)
 100  target environments    110-crossplane-azure   both Crossplane managed identities in one  idp-rosa/<env>/110-crossplane-azure/...
      persistent                                    locked group, federated credentials, the
                                                    VM group, roles, Azure Policy guardrails
                                                    (ADR-0025, ADR-0027)
                                  │ reads 030 ▼
                             100-crossplane-aws     IAM roles for Crossplane's S3, EC2 and     idp-rosa/<env>/100-crossplane-aws/...
                                                    Secrets Manager providers, VM instance
                                                    role + profile (ADR-0022, ADR-0026)
                                  │ reads 020, 030 ▼
 010  ROSA foundations       030-cluster-iam        managed OIDC config + IAM OIDC provider,   idp-rosa/<env>/030-cluster-iam/...
      persistent                                    operator roles (<cluster prefix>-*)
                             020-network            VPC, private + public subnet per AZ,       idp-rosa/<env>/020-network/...
                                                    IGW, NAT gateway(s), route tables
      once per account       010-account-roles      HCP account roles (idp-HCP-ROSA-*),        idp-rosa/account/010-account-roles/...
                                                    monthly AWS budget, account guardrails
 00   once per account       00-bootstrap           S3 state bucket (versioned, encrypted)     local file (by design)
```

`make cluster-down` destroys only `500-cluster`. Everything below it survives, which makes the next
`make cluster-up` faster and means nothing account-wide is ever touched by the daily cycle.

## What lives where

```text
 AWS account (eu-west-2)                                   Red Hat (OCM)
 ┌───────────────────────────────────────────────┐        ┌──────────────────────────────┐
 │ VPC 10.67.0.0/20 (sandbox)                     │        │ Hosted control plane         │
 │  ├─ public subnet  ── NAT GW, public NLB/ELB   │◀──────▶│ (API server, etcd) runs in   │
 │  └─ private subnet ── worker EC2 (machine pool)│ Private│ Red Hat's service account    │
 │                                                │  Link  └──────────────────────────────┘
 │ IAM: account roles, operator roles, OIDC prov. │        Managed OIDC config (issuer)
 │ S3: terraform state   Secrets Mgr: admin creds │
 └───────────────────────────────────────────────┘
```

- With HCP, the **control plane is not in your account**: you pay a ROSA service fee for it plus EC2 for workers.
- Address ranges come from the [network address plan](../adr/0015-network-address-plan.md); the sandbox VPC is `10.67.0.0/20`.
- The cluster is **public** (API + default ingress reachable from the internet), per the phase-1 decision.

## What else is in the account

The AWS account holds only what this repo builds, plus three things it never changes
([ADR-0031](../adr/0031-own-the-whole-aws-account-except-the-ocm-role.md)):

- the OCM role `ManagedOpenShift-OCM-Role-*`, which links the account to the Red Hat organisation;
- what the AWS organisation runs: Control Tower, single sign-on and the partner's roles;
- AWS's own service-linked roles and default VPCs.

## Multi-cluster direction (phase 3)

Each additional cluster gets its own `config/<env>/` directory and its own `20/30/40` state keys.
Account roles (10) are shared. An IDP cluster and a workload cluster are just two environments,
for example `config/idp/` and `config/workloads/`.
