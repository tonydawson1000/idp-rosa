# idp-rosa

Terraform-managed **Red Hat OpenShift Service on AWS with Hosted Control Planes (ROSA HCP)** clusters
for the internal developer platform (IDP). Every setting lives in `config/` as YAML; every change goes
through `make`.

## Where we are

| Phase | Scope | Status |
|---|---|---|
| 1 | One **sandbox** cluster in `eu-west-2`, destroyed and recreated daily | In progress |
| 2 | Automate start-of-day / end-of-day (CI/CD platform: [ADR-0011](adr/0011-ci-cd-platform.md)) | Planned |
| 3 | **IDP cluster** (platform components) + **workload cluster** (targets deployed to from the IDP) | Planned |
| 4 | SSO identity provider replacing htpasswd ([ADR-0008](adr/0008-htpasswd-now-oidc-later.md)) | Planned |

## Start here

- Setting up your machine (macOS, Linux, Windows/WSL2)? [Workstation setup](getting-started/workstation-setup.md)
- New AWS account? [AWS account prerequisites](getting-started/aws-account-prerequisites.md)
- Account already prepared? [First deployment](getting-started/first-deployment.md)
- Contributing a change (branches, commits, PRs)? [Contributing](contributing.md)
- Daily use: [Cluster up](runbooks/cluster-up.md) and [Cluster down](runbooks/cluster-down.md)
- Why things are the way they are: [Decisions (ADRs)](adr/index.md)
- How it fits together: [Architecture overview](architecture/overview.md)
