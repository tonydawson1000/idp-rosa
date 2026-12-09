---
name: cost-check
description: Read-only inventory and explanation of what in the AWS account is costing money (ROSA clusters, EC2, NAT, EIPs, load balancers, volumes) and of the Azure resource groups the platform manages, spotting orphans, and estimating the cost impact of config changes. Use when the user asks about cost, spend, budget, "is anything still running", or before/after cluster-down.
---

# Cost check

1. Run `make cost-check`. Read-only.
2. Classify every billable item:
   - **ours, expected** (tagged `project=idp-rosa`, matches current state)
   - **ours, unexpected** (for example instances or load balancers after `cluster-down`): possible orphans → `docs/runbooks/orphan-cleanup.md`
   - **pre-existing / not ours** (the Black Belt cluster, `ManagedOpenShift*`, other groups in the Azure
     subscription): report only, never act
   - **Azure groups of ours**: empty is free; `HAS RESOURCES` or `TTL PASSED` needs a look. Never print Azure IDs.
3. For proposed config changes (machine type, replicas, AZs, `single_nat_gateway`), explain the direction and the
   main drivers of the cost change. Don't quote prices from memory: point to the AWS ROSA / EC2 / VPC pricing pages,
   or use AWS Pricing / Cost Explorer read-only queries if the user wants numbers.
4. Mention the account-wide budget (`config/account.yaml → budget`) and whether alerts are configured.
5. Never delete, stop or modify resources from this skill. Recommend and wait for an explicit request.
