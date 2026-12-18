#!/usr/bin/env bash
# READ-ONLY preflight checks before any apply. Makes no changes to AWS or OCM.
# rosa runs as the Red Hat service account in its own local config (scripts/lib/rosa-login.sh).
# Usage: scripts/preflight.sh [env]
set -uo pipefail

ENV="${1:-sandbox}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/rosa-login.sh
. "$ROOT/scripts/lib/rosa-login.sh"
cfg() { awk -v k="$1:" '$1 == k { print $2; exit }' "$ROOT/config/account.yaml"; }
REGION="$(cfg region)"
PREFIX="$(awk '/^account_roles:/{f=1} f && $1=="prefix:"{print $2; exit}' "$ROOT/config/account.yaml")"

fail=0
ok()   { printf "  [ OK ] %s\n" "$*"; }
warn() { printf "  [WARN] %s\n" "$*"; }
bad()  { printf "  [FAIL] %s\n" "$*"; fail=1; }

echo "== Platform"
case "$(uname -s)" in
  Darwin) ok "macOS ($(uname -m))" ;;
  Linux)
    if grep -qi microsoft /proc/version 2>/dev/null; then
      ok "Windows via WSL ($(uname -m))"
      [[ "$ROOT" == /mnt/* ]] && warn "repo is under $ROOT: clone inside the Linux filesystem (e.g. ~/src) for speed and LF line endings"
    else
      ok "Linux ($(uname -m))"
    fi
    ;;
  MINGW* | MSYS* | CYGWIN*) bad "native Windows shell is not supported: use WSL2 (docs/getting-started/workstation-setup.md)" ;;
  *) warn "untested platform: $(uname -s)" ;;
esac

echo "== Tools"
for t in make jq; do
  command -v "$t" >/dev/null && ok "$t found" || bad "$t not installed (see docs/getting-started/workstation-setup.md)"
done
for t in terraform aws rosa oc; do
  command -v "$t" >/dev/null && ok "$t found" || bad "$t not installed"
done
want_tf="$(cat "$ROOT/.terraform-version")"
have_tf="$(terraform version -json 2>/dev/null | awk -F'"' '/terraform_version/{print $4}')"
[[ "$have_tf" == "$want_tf" ]] && ok "terraform $have_tf" || warn "terraform $have_tf (repo pins $want_tf)"

echo "== AWS"
if aws sts get-caller-identity >/dev/null 2>&1; then
  ok "AWS credentials valid (profile: ${AWS_PROFILE:-default})"
else
  bad "no valid AWS credentials (export AWS_PROFILE=... and log in)"
fi
ok "target region: $REGION"

echo "== Red Hat / OCM"
[[ -n "${RHCS_CLIENT_ID:-}" && -n "${RHCS_CLIENT_SECRET:-}" ]] &&
  ok "RHCS_CLIENT_ID / RHCS_CLIENT_SECRET set" ||
  bad "RHCS_CLIENT_ID / RHCS_CLIENT_SECRET not set (Red Hat service account)"
if ensure_rosa_login; then
  if [[ -n "${RHCS_CLIENT_ID:-}" && -n "${RHCS_CLIENT_SECRET:-}" ]]; then
    ok "rosa CLI logged in (service account, script-only login)"
  else
    ok "rosa CLI logged in (your personal login)"
  fi
  rosa verify quota --region "$REGION" >/dev/null 2>&1 && ok "AWS quota sufficient for ROSA in $REGION" ||
    warn "rosa verify quota reported a problem in $REGION (run it directly for detail)"
  existing="$(rosa list account-roles --output json 2>/dev/null |
    grep -o "\"RoleName\": *\"${PREFIX}-HCP-ROSA-[A-Za-z]*-Role\"" | wc -l | tr -d ' ')"
  [[ "$existing" == "0" ]] &&
    ok "no existing account roles with prefix '$PREFIX' (no collision)" ||
    warn "$existing account role(s) with prefix '$PREFIX' already exist: fine if this repo created them, otherwise a collision"
  # Red Hat retires older patch releases; a pinned version that's gone fails cluster-up.
  want_ocp="$(awk -F'"' '$1 ~ /^openshift_version:/ { print $2; exit }' "$ROOT/config/$ENV/cluster.yaml" 2>/dev/null)"
  if [[ -z "$want_ocp" ]]; then
    warn "no openshift_version in config/$ENV/cluster.yaml; skipping version check"
  elif AWS_REGION="$REGION" rosa list versions --hosted-cp 2>/dev/null | awk -v v="$want_ocp" '$1 == v { f = 1 } END { exit !f }'; then
    ok "OpenShift $want_ocp (config/$ENV/cluster.yaml) is still offered"
  else
    bad "OpenShift $want_ocp (config/$ENV/cluster.yaml) is not offered: update openshift_version in a pull request. Newest offered 4.x:"
    AWS_REGION="$REGION" rosa list versions --hosted-cp 2>/dev/null | awk '$1 ~ /^4\./ { print "         " $1 }' | head -5
  fi
else
  warn "rosa CLI not logged in: the service-account login failed (check RHCS_CLIENT_ID / RHCS_CLIENT_SECRET); skipping quota/role/version checks"
fi

echo "== Budget alerts"
if [[ -n "${TF_VAR_budget_alert_emails:-}" ]]; then
  n="$(printf '%s' "$TF_VAR_budget_alert_emails" | grep -o '@' | wc -l | tr -d ' ')"
  ok "TF_VAR_budget_alert_emails set ($n recipient(s))"
else
  bad "TF_VAR_budget_alert_emails not set (needed for 010-account-roles; kept out of git)"
fi

echo "== Config ($ENV)"
missing="$(grep -nE 'null # REQUIRED|"" # REQUIRED|\[\] # REQUIRED' \
  "$ROOT/config/account.yaml" "$ROOT/config/$ENV/"*.yaml 2>/dev/null | sed "s|$ROOT/||")"
if [[ -z "$missing" ]]; then
  ok "all REQUIRED values set"
else
  bad "REQUIRED values still unset:"
  echo "$missing" | sed 's/^/         /'
fi

echo
[[ $fail -eq 0 ]] && echo "Preflight PASSED" || echo "Preflight FAILED"
exit $fail
