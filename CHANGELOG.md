# Changelog

All notable changes to this repository, generated from [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/)
by [git-cliff](https://git-cliff.org). **Do not edit by hand.** Run `make changelog` (see `docs/contributing.md`).

## 2026-12

- **chore(repo):** retire rosa-demo1 references and set the budget for the sandbox
- **feat(repo)!:** number stacks in bands and give crossplane one stack per cloud
- **chore(config):** move the sandbox gitops pin to the team request apis
- **feat(scripts):** give the team request apis their platform settings in gitops-up
- **docs(adr):** request every golden-path resource through a team request api
- **feat(scripts):** adopt aws golden-path vms after a cluster rebuild
- **fix(scripts):** pass the azure subscription to the vm golden path in gitops-up phase 6
- **docs(docs):** make the allowed signers step safe to rerun and strip windows line endings
- **docs(adr):** propose adopting aws golden-path vms after a rebuild by tag lookup
- **fix(scripts):** list the azure vm group as ours in the cost check
- **fix(scripts):** check every azure provider configuration in gitops-up phase 4
- **chore(config):** pin the gitops bootstrap to the azure vm golden path
- **feat(cluster-iam):** add the azure vm golden path stack, guardrails and gitops-up settings
- **docs(adr):** correct the aws vm first boot for https-only outbound
- **chore(config):** pin the gitops bootstrap to the named requests controller rights
- **chore(config):** pin the gitops bootstrap to the aws vm golden path
- **feat(cluster-iam):** add the aws vm golden path stack, roles and gitops-up settings
- **docs(docs):** cover fedora wsl, the azure cli, git identity and common setup problems in workstation setup
- **feat(scripts):** add orphan-cleanup for security groups left by deleted clusters
- **feat(scripts):** add one-command sandbox up and down with a result summary
- **chore(config):** pin the gitops bootstrap to the git-managed activation policy
- **feat(scripts):** cover the azure resource groups in the cost check
- **fix(scripts):** expect the azure token on the provider family in gitops-up
- **feat(scripts):** apply the azure provider sign-in in gitops-up
- **feat(cluster-iam):** add the azure identity stack for crossplane resource groups
- **fix(scripts):** check bootstrap rbac without argo cd kinds on a fresh cluster
- **fix(config):** pin the bootstrap with the s3 provider's sts token audience
- **fix(scripts):** wait for argo cd to sync main before skipping crossplane phase 3
- **feat(scripts):** apply crossplane runtime config and check argo cd rights in gitops-up
- **feat(cluster-iam):** add the crossplane s3 provider role and account guardrails
- **docs(adr):** guard argo cd rights with an admission policy and derive the role arn
- **docs(adr):** decide argo cd controller rights and the crossplane install
- **feat(scripts):** add the gitops up/down layer and a password-safe cluster login
- **docs(adr):** accept the repository strategy and keep crossplane resources across rebuilds
- **feat(scripts):** log rosa in with the service account in preflight and cost-check
- **fix(scripts):** list security groups left by deleted clusters in cost-check
- **docs(docs):** add start-of-day checks and the env file to the runbooks
- **docs(docs):** add target-state architecture diagram
- **docs(adr):** make the git workflow independent of the git host
- **fix(scripts):** list all untagged instances and label EIPs and load balancers in cost-check
- **fix(network):** tag resources with env and scope flow-log role trust

## 2026-11

- **feat(config)!:** configure sandbox network, cluster sizing and account budget
- **docs(adr):** add network address plan and cluster sizing decisions
- **feat(claude):** add rosa-aws-black-belt-ninja agent
- **fix(scripts):** print ruleset id once in github-settings
- **feat(repo):** scaffold ROSA HCP platform with Terraform, docs and Claude tooling
- **chore(repo):** initialize repository
