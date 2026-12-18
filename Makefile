# idp-rosa: single entry point. All Terraform runs go through scripts/tf.sh.
# Run `make help` for targets. ENV defaults to sandbox.

ENV   ?= sandbox
STACK ?=

# Stack bands (ADR-0030): 00 the state bucket; 010-099 account and cluster foundations; 100-199 target environments
# (one stack per place the IDP deploys into); 200-499 reserved for platform services; 500-599 clusters (daily).
FOUNDATION_STACKS := 010-account-roles 020-network 030-cluster-iam
TARGET_STACKS     := 100-crossplane-aws 110-crossplane-azure # ADR-0030: Crossplane's identity per cloud, applied on their own (110 needs az login)
CLUSTER_STACK     := 500-cluster
ALL_STACKS        := 00-bootstrap $(FOUNDATION_STACKS) $(TARGET_STACKS) $(CLUSTER_STACK)

TF := scripts/tf.sh

.DEFAULT_GOAL := help
.PHONY: help preflight bootstrap init plan apply destroy output sandbox-up sandbox-down orphan-cleanup \
        foundation-plan foundation-up cluster-plan cluster-up cluster-down \
        cluster-login cluster-logout gitops-up gitops-down gitops-status \
        status cost-check fmt validate lint docs docs-serve diagrams \
        hooks changelog changelog-check git-host-settings

help: ## Show this help
	@awk 'BEGIN {FS = ":.*##"; printf "Usage: make <target> [ENV=sandbox] [STACK=..]\n\n"} \
	  /^[a-zA-Z_-]+:.*##/ { printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

## ---- Checks ---------------------------------------------------------------
preflight: ## Read-only checks: tools, AWS/OCM login, quota, role prefix collisions, REQUIRED config
	@scripts/preflight.sh $(ENV)

## ---- One stack ------------------------------------------------------------
bootstrap: ## Create the S3 state bucket (once per AWS account; local state)
	@$(TF) apply 00-bootstrap $(ENV)

init: _need-stack ## terraform init STACK=<stack>
	@$(TF) init $(STACK) $(ENV)

plan: _need-stack ## terraform plan STACK=<stack>
	@$(TF) plan $(STACK) $(ENV)

apply: _need-stack ## terraform apply STACK=<stack> (asks for approval)
	@$(TF) apply $(STACK) $(ENV)

destroy: _need-stack ## terraform destroy STACK=<stack> (foundations need CONFIRM_FOUNDATION_DESTROY=yes)
	@$(TF) destroy $(STACK) $(ENV)

output: _need-stack ## terraform output STACK=<stack>
	@$(TF) output $(STACK) $(ENV)

## ---- Layers ---------------------------------------------------------------
foundation-plan: ## Plan all persistent foundation layers (10 -> 30)
	@set -e; for s in $(FOUNDATION_STACKS); do $(TF) plan $$s $(ENV); done

foundation-up: ## Apply all persistent foundation layers (10 -> 30)
	@set -e; for s in $(FOUNDATION_STACKS); do $(TF) apply $$s $(ENV); done

cluster-plan: ## Plan the ROSA cluster layer
	@$(TF) plan $(CLUSTER_STACK) $(ENV)

cluster-up: ## Create the ROSA cluster (start of day)
	@$(TF) apply $(CLUSTER_STACK) $(ENV)

cluster-down: ## Destroy ONLY the ROSA cluster; foundations stay (end of day)
	@$(TF) destroy $(CLUSTER_STACK) $(ENV)

sandbox-up: ## Start of day in one command: sign-ins, preflight, cluster-up, gitops-up, summary (sandbox only)
	@scripts/sandbox.sh up

sandbox-down: ## End of day in one command: cluster-down (stack 500 only), cost-check, summary (sandbox only)
	@scripts/sandbox.sh down

cluster-login: ## Log in to the env's cluster as cluster-admin; prints the KUBECONFIG to export
	@scripts/cluster-login.sh login $(ENV)

cluster-logout: ## Revoke the cluster-login token and delete its kubeconfig
	@scripts/cluster-login.sh logout $(ENV)

## ---- GitOps (not Terraform; ADR-0020) ---------------------------------------
gitops-up: ## Install OpenShift GitOps + the root application on the env's cluster (after cluster-up)
	@scripts/gitops.sh up $(ENV)

gitops-down: ## Remove GitOps, keep what it deployed (dry run; CONFIRM_GITOPS_DOWN=yes to act)
	@CONFIRM_GITOPS_DOWN=$(CONFIRM_GITOPS_DOWN) scripts/gitops.sh down $(ENV)

gitops-status: ## Show the GitOps operator, Argo CD and Applications (read-only)
	@scripts/gitops.sh status $(ENV)

## ---- Operations -----------------------------------------------------------
status: ## Show cluster outputs and ROSA cluster list (read-only)
	@$(TF) output $(CLUSTER_STACK) $(ENV) || true
	@rosa list clusters || true

cost-check: ## Inventory of billable resources still running (read-only)
	@scripts/cost-check.sh

orphan-cleanup: ## Delete security groups left by deleted clusters, only if all are LEFTOVER (dry run unless CONFIRM_ORPHAN_CLEANUP=yes)
	@CONFIRM_ORPHAN_CLEANUP=$(CONFIRM_ORPHAN_CLEANUP) scripts/orphan-cleanup.sh

## ---- Git workflow (ADR-0018) ---------------------------------------------
hooks: ## Install pre-commit + commit-msg (Conventional Commits) git hooks
	@pre-commit install

changelog: ## Regenerate CHANGELOG.md from main + this branch's PR title (TITLE="type(scope): ..." to override)
	@scripts/changelog.sh "$(TITLE)"

changelog-check: ## Fail if CHANGELOG.md is out of date (what the PR check runs)
	@CHECK=1 scripts/changelog.sh "$(TITLE)"

git-host-settings: ## Show the git host's merge settings + main protection (APPLY=1 to apply)
	@APPLY=$(APPLY) scripts/git-host-settings.sh

## ---- Quality & docs -------------------------------------------------------
fmt: ## terraform fmt all stacks
	@terraform fmt -recursive stacks

validate: ## terraform validate all stacks, and check stack boundaries (no backend, no credentials needed)
	@scripts/check-stack-boundaries.sh
	@set -e; for s in $(ALL_STACKS); do \
	  terraform -chdir=stacks/$$s init -backend=false -input=false >/dev/null && \
	  terraform -chdir=stacks/$$s validate -no-color | sed "s|^|$$s: |"; done

lint: ## Run every pre-commit hook against all files
	@pre-commit run --all-files

docs: ## Regenerate terraform-docs reference pages and build the docs site (strict)
	@set -e; for s in $(ALL_STACKS); do \
	  terraform-docs markdown table --config .terraform-docs.yml stacks/$$s > docs/reference/$$s.md; done
	@mkdocs build --strict

docs-serve: ## Preview the docs site locally
	@mkdocs serve

diagrams: ## Regenerate architecture diagrams (needs python3 + Graphviz; local venv .venv-diagrams)
	@command -v dot >/dev/null || { echo "Graphviz 'dot' not found, see scripts/diagrams/requirements.txt"; exit 1; }
	@test -x .venv-diagrams/bin/python || python3 -m venv .venv-diagrams
	@.venv-diagrams/bin/pip install -q --disable-pip-version-check -r scripts/diagrams/requirements.txt
	@.venv-diagrams/bin/python scripts/diagrams/target_state.py
	@echo "Wrote docs/architecture/img/target-state.png"

_need-stack:
	@test -n "$(STACK)" || { echo "STACK is required, one of: $(ALL_STACKS)"; exit 1; }
