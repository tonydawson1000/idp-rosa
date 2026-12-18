#!/usr/bin/env bash
# The daily sandbox routine in one command, with a result summary at the end.
#
#   scripts/sandbox.sh up     sign-ins -> preflight -> cluster-up -> gitops-up -> cluster-login -> status
#   scripts/sandbox.sh down   sign-in  -> cluster-down -> cost-check
#
# Only the cluster layer (stack 500) is auto-approved, and only for the sandbox environment: it is rebuilt every day
# (ADR-0019 keeps what Crossplane created). Foundation stacks, gitops-down and anything else still need their own
# commands. Sign-ins: if the AWS (or, for gitops, Azure) session has expired, it starts the browser sign-in and waits
# for you to approve it. Loads ~/.config/idp-rosa/env (override with IDP_ENV_FILE) if it exists.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACTION="${1:-}"
ENV="${2:-sandbox}"
ENV_FILE="${IDP_ENV_FILE:-$HOME/.config/idp-rosa/env}"

usage() { echo "usage: scripts/sandbox.sh up|down [sandbox]" >&2; exit 2; }
[[ "$ACTION" == "up" || "$ACTION" == "down" ]] || usage
if [[ "$ENV" != "sandbox" ]]; then
  echo "ERROR: only the sandbox is rebuilt daily; use make cluster-up / cluster-down ENV=$ENV for other environments" >&2
  exit 2
fi

if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck source=/dev/null
  . "$ENV_FILE"
  set +a
fi

cd "$ROOT" || exit 1
STEPS=""      # "name|result|seconds" lines for the summary
FAILED=""
START=$(date +%s)

step() {  # step <name> <command...>: run, time and record one step; stop at the first failure
  local name="$1" t0 rc
  shift
  [[ -n "$FAILED" ]] && { STEPS="$STEPS$name|skipped|0"$'\n'; return 1; }
  echo
  echo "==== $name"
  t0=$(date +%s)
  "$@"
  rc=$?
  if [[ $rc -eq 0 ]]; then
    STEPS="$STEPS$name|ok|$(($(date +%s) - t0))"$'\n'
  else
    STEPS="$STEPS$name|FAILED (exit $rc)|$(($(date +%s) - t0))"$'\n'
    FAILED="$name"
  fi
  return $rc
}

aws_signin() {
  if aws sts get-caller-identity >/dev/null 2>&1; then
    echo "AWS session OK (profile ${AWS_PROFILE:-default})"
    return 0
  fi
  echo "ACTION NEEDED: approve the AWS sign-in in your browser (profile ${AWS_PROFILE:-default})."
  echo "WSL/SSH without a browser: run 'aws sso login --use-device-code' yourself, then re-run."
  aws sso login || return 1
  aws sts get-caller-identity >/dev/null 2>&1
}

azure_signin() {  # only when the Azure provider is configured (gitops-up phase 4 needs it)
  [[ -f "$ROOT/config/$ENV/azure.yaml" ]] || { echo "no Azure config: skipped"; return 0; }
  command -v az >/dev/null 2>&1 || { echo "ERROR: az isn't installed (needed by gitops-up phase 4)"; return 1; }
  [[ -n "${ARM_SUBSCRIPTION_ID:-}" ]] || { echo "ERROR: ARM_SUBSCRIPTION_ID isn't set (see the Crossplane Azure up runbook)"; return 1; }
  if az account show --subscription "$ARM_SUBSCRIPTION_ID" >/dev/null 2>&1; then
    echo "Azure session OK"
    return 0
  fi
  echo "ACTION NEEDED: approve the Azure sign-in in your browser."
  # No interactive subscription picker: there's no terminal to answer it.
  AZURE_CORE_LOGIN_EXPERIENCE_V2=off az login --output none || return 1
  az account show --subscription "$ARM_SUBSCRIPTION_ID" >/dev/null 2>&1
}

summary() {
  local total=$(($(date +%s) - START)) name result secs
  echo
  echo "==================== sandbox $ACTION: summary ===================="
  printf '  %-14s %-20s %s\n' "Step" "Result" "Time"
  while IFS='|' read -r name result secs; do
    [[ -z "$name" ]] && continue
    printf '  %-14s %-20s %dm%02ds\n' "$name" "$result" $((secs / 60)) $((secs % 60))
  done <<<"$STEPS"
  printf '  %-14s %-20s %dm%02ds\n' "total" "" $((total / 60)) $((total % 60))
  if [[ -n "$FAILED" ]]; then
    echo "RESULT: FAILED at '$FAILED'. Scroll up for its output; the runbooks' 'If it fails' tables list the usual causes."
    return 1
  fi
  echo "RESULT: SUCCESS"
}

if [[ "$ACTION" == "up" ]]; then
  step "aws sign-in" aws_signin
  step "azure sign-in" azure_signin
  step "preflight" make --no-print-directory preflight ENV="$ENV"
  step "cluster-up" env AUTO_APPROVE=1 make --no-print-directory cluster-up ENV="$ENV"
  step "gitops-up" make --no-print-directory gitops-up ENV="$ENV"
  step "cluster-login" make --no-print-directory cluster-login ENV="$ENV"  # fresh kubeconfig for the new cluster
  step "status" make --no-print-directory gitops-status ENV="$ENV"
else
  step "aws sign-in" aws_signin
  step "cluster-down" env AUTO_APPROVE=1 make --no-print-directory cluster-down ENV="$ENV"
  step "cost-check" make --no-print-directory cost-check
fi
summary
