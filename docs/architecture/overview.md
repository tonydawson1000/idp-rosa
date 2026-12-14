# Architecture overview

This page explains how the layers fit together. For the end state we are building towards (platform,
workloads and sandbox clusters) and what is done so far, see [Target state](target-state.md).

## Layers

The platform is split into independently-applied Terraform **stacks**, ordered by how often they change
([ADR-0004](../adr/0004-layered-stacks-and-state-split.md)). Each stack has its own state file and reads
the outputs of the layers beneath it with `terraform_remote_state`.

```text
 lifecycle            stack                 creates                                   state key
 ───────────────────  ────────────────────  ────────────────────────────────────────  ─────────────────────────────────────────
 daily (up/down)      40-cluster            ROSA HCP cluster, default machine pool,   idp-rosa/<env>/40-cluster/...
                                            htpasswd cluster-admin, admin secret
                          │ reads ▼
 persistent/azure-vm  37-azure-vm           Azure managed identity + federated         idp-rosa/<env>/37-azure-vm/...
                                            credentials for the VM providers, VM
                                            role, Azure Policy guardrails (ADR-0027)
                          │ reads 30 ▼
 persistent/aws-vm    36-aws-vm             IAM roles for Crossplane's EC2 and        idp-rosa/<env>/36-aws-vm/...
                                            Secrets Manager providers, VM instance
                                            role + profile (ADR-0026)
                          │ reads 20, 30 ▼
 persistent/azure     35-azure-identity     Azure managed identity + federated         idp-rosa/<env>/35-azure-identity/...
                                            credential, resource-group role, Azure
                                            Policy guardrail (ADR-0025)
                          │ reads 30 ▼
 persistent/cluster   30-cluster-iam        managed OIDC config + IAM OIDC provider,  idp-rosa/<env>/30-cluster-iam/...
                                            operator roles (<cluster prefix>-*),
                                            Crossplane S3 provider role (optional)
 persistent/env       20-network            VPC, private + public subnet per AZ,      idp-rosa/<env>/20-network/...
                                            IGW, NAT gateway(s), route tables
 once per account     10-account-roles      HCP account roles (idp-HCP-ROSA-*),       idp-rosa/account/10-account-roles/...
                                            monthly AWS budget, account guardrails
 once per account     00-bootstrap          S3 state bucket (versioned, encrypted)    local file (by design)
```

`make cluster-down` destroys only `40-cluster`. Everything below it survives, which makes the next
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

## Coexistence

The account also holds a pre-existing ROSA cluster built with the ROSA CLI and its `ManagedOpenShift-*`
roles. This repo never reads or changes those ([ADR-0007](../adr/0007-coexist-with-existing-rosa.md)).

## Multi-cluster direction (phase 3)

Each additional cluster gets its own `config/<env>/` directory and its own `20/30/40` state keys.
Account roles (10) are shared. An IDP cluster and a workload cluster are just two environments,
for example `config/idp/` and `config/workloads/`.
