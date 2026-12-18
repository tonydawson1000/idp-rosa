#!/usr/bin/env bash
# Single wrapper for every Terraform operation (called by the Makefile, CI and Claude skills).
# Resolves the remote state bucket/key from config/account.yaml + the current AWS account,
# so no account-specific values are ever committed.
#
# Usage: scripts/tf.sh <init|plan|apply|destroy|output> <stack> [env]
#   AUTO_APPROVE=1                   skip Terraform's interactive approval (automation only)
#   CONFIRM_FOUNDATION_DESTROY=yes   required to destroy any persistent stack: everything except the daily clusters
#                                    (500-599). 00-bootstrap is never destroyed.
set -euo pipefail

ACTION="${1:?usage: tf.sh <init|plan|apply|destroy|output> <stack> [env]}"
STACK="${2:?stack required, e.g. 500-cluster}"
ENV="${3:-sandbox}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIR="$ROOT/stacks/$STACK"
ACCOUNT_CFG="$ROOT/config/account.yaml"

die() { echo "ERROR: $*" >&2; exit 1; }
cfg() { awk -v k="$1:" '$1 == k { print $2; exit }' "$ACCOUNT_CFG"; }

[[ -d "$DIR" ]] || die "unknown stack '$STACK' (see stacks/)"

PROJECT="$(cfg project)"
REGION="$(cfg region)"
BUCKET_PREFIX="$(cfg bucket_prefix)"

case "$STACK" in
  00-bootstrap | 010-account-roles) SCOPE="account" ;;
  *)
    SCOPE="$ENV"
    [[ -d "$ROOT/config/$ENV" ]] || die "no config for env '$ENV' (expected config/$ENV/)"
    ;;
esac

if [[ "$ACTION" == "destroy" ]]; then
  case "$STACK" in
    00-bootstrap) die "refusing to destroy the state bucket stack (see docs/runbooks/bootstrap-new-account.md)" ;;
    5[0-9][0-9]-*) ;; # clusters: the daily layer (ADR-0030 bands)
    *)
      [[ "${CONFIRM_FOUNDATION_DESTROY:-}" == "yes" ]] ||
        die "$STACK is a persistent foundation layer. Re-run with CONFIRM_FOUNDATION_DESTROY=yes if you really mean it."
      ;;
  esac
fi

case "$STACK" in
  010-* | 030-* | 5[0-9][0-9]-*)
    [[ -n "${RHCS_CLIENT_ID:-}" && -n "${RHCS_CLIENT_SECRET:-}" ]] ||
      die "RHCS_CLIENT_ID / RHCS_CLIENT_SECRET (Red Hat service account) must be set for $STACK"
    ;;
esac

# Azure stacks (ADR-0025): the subscription comes from the private environment file, the sign-in from the Azure CLI.
if [[ "$STACK" == 110-crossplane-azure && "$ACTION" =~ ^(plan|apply|destroy)$ ]]; then
  [[ "${ARM_SUBSCRIPTION_ID:-}" =~ ^[0-9a-fA-F-]{36}$ ]] ||
    die "ARM_SUBSCRIPTION_ID must be set for $STACK (kept out of git; see config/<env>/azure.yaml in docs/configuration.md)"
  command -v az >/dev/null && az account show >/dev/null 2>&1 ||
    die "$STACK signs in with the Azure CLI: run 'az login' first"
fi

if [[ "$STACK" == 010-* && "$ACTION" =~ ^(plan|apply)$ && -z "${TF_VAR_budget_alert_emails:-}" ]]; then
  die "TF_VAR_budget_alert_emails must be set for $STACK (kept out of git), e.g. export TF_VAR_budget_alert_emails='[\"team@example.com\"]'"
fi

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)" ||
  die "no AWS credentials (set AWS_PROFILE and log in)"
STATE_BUCKET="${BUCKET_PREFIX}-${ACCOUNT_ID}"
STATE_KEY="${PROJECT}/${SCOPE}/${STACK}/terraform.tfstate"

export TF_VAR_env="$ENV"
export TF_VAR_state_bucket="$STATE_BUCKET"
export TF_IN_AUTOMATION="${TF_IN_AUTOMATION:-}"

tf() { terraform -chdir="$DIR" "$@"; }

tf_init() {
  if [[ "$STACK" == "00-bootstrap" ]]; then
    tf init -input=false # local state by design (ADR-0005)
  else
    tf init -input=false -reconfigure \
      -backend-config="$ROOT/backend/common.hcl" \
      -backend-config="bucket=$STATE_BUCKET" \
      -backend-config="key=$STATE_KEY" \
      -backend-config="region=$REGION"
  fi
}

approve_flag() { [[ "${AUTO_APPROVE:-}" == "1" ]] && echo "-auto-approve" || true; }

echo ">> $ACTION $STACK (env=$ENV, scope=$SCOPE, profile=${AWS_PROFILE:-default}, region=$REGION)"

case "$ACTION" in
  init) tf_init ;;
  plan)
    tf_init
    # The saved plan holds variable values (e.g. budget emails) in plain text. It is gitignored
    # and removed by the next apply/destroy of this stack.
    tf plan -input=false -out=tfplan
    ;;
  apply)
    tf_init
    rm -f "$DIR/tfplan" # stale once we apply; don't leave variable values lying around
    # shellcheck disable=SC2046
    tf apply -input=false $(approve_flag)
    ;;
  destroy)
    tf_init
    rm -f "$DIR/tfplan"
    # shellcheck disable=SC2046
    tf destroy -input=false $(approve_flag)
    ;;
  output)
    tf_init >/dev/null
    tf output
    ;;
  *) die "unknown action '$ACTION'" ;;
esac
