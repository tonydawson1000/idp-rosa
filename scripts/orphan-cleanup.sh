#!/usr/bin/env bash
# Deletes the security groups that deleted ROSA HCP clusters left behind (docs/runbooks/orphan-cleanup.md).
# Dry run unless CONFIRM_ORPHAN_CLEANUP=yes. All or nothing: it deletes only when EVERY candidate (each of our
# tagged groups whose cluster is gone) is classified LEFTOVER by scripts/lib/leftover-sgs.sh; if any candidate fails
# a check, or Red Hat can't be asked which clusters exist, it deletes nothing. Groups of live clusters are left alone.
# Never touches anything without our project tag (so never ManagedOpenShift or anything else we did not create).
# Usage: scripts/orphan-cleanup.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REGION="$(awk '$1 == "region:" { print $2; exit }' "$ROOT/config/account.yaml")"
PROJECT="$(awk '$1 == "project:" { print $2; exit }' "$ROOT/config/account.yaml")"
AWS=(aws --region "$REGION" --output table)
# shellcheck source=lib/rosa-login.sh
. "$ROOT/scripts/lib/rosa-login.sh"
# shellcheck source=lib/leftover-sgs.sh
. "$ROOT/scripts/lib/leftover-sgs.sh"

die() { echo "ERROR: $*" >&2; exit 1; }

aws sts get-caller-identity >/dev/null 2>&1 || die "not logged in to AWS (aws sso login)"
ensure_rosa_login || true
out="$(AWS_REGION="$REGION" rosa list clusters 2>&1)" ||
  die "can't ask Red Hat which clusters exist (rosa: $(printf '%s\n' "$out" | head -1)); deleting nothing"
LIVE_IDS="$(printf '%s\n' "$out" | awk 'NR > 1 { print $1 }')"
ROSA_OK=1

rows="$(leftover_sg_rows)"
echo "== Security groups left by deleted clusters (tagged project=$PROJECT)"
printf '  %-22s %-12s %-34s %-5s %s\n' "Id" "Cluster" "Cluster id" "ENIs" "Status"
candidates="" blocked=""
while IFS=$'\t' read -r sg cluster cid name enis status; do
  [[ -z "$sg" ]] && continue
  printf '  %-22s %-12s %-34s %-5s %s\n' "$sg" "$cluster" "$cid" "$enis" "$status"
  case "$status" in
    "in use (cluster exists)") ;;  # a live cluster's group: not a candidate
    LEFTOVER) candidates="$candidates $sg" ;;
    *) blocked="$blocked $sg" ;;
  esac
done <<<"$rows"

if [[ -n "$blocked" ]]; then
  die "not every candidate is a LEFTOVER (check:$blocked); deleting nothing. See docs/runbooks/orphan-cleanup.md"
fi
if [[ -z "$candidates" ]]; then
  echo "Nothing to delete."
  exit 0
fi
if [[ "${CONFIRM_ORPHAN_CLEANUP:-}" != "yes" ]]; then
  echo "Dry run: would delete$candidates"
  echo "To delete them: CONFIRM_ORPHAN_CLEANUP=yes make orphan-cleanup"
  exit 0
fi

failed=0
for sg in $candidates; do
  if "${AWS[@]}" ec2 delete-security-group --group-id "$sg" >/dev/null; then
    echo "deleted: $sg"
  else
    echo "FAILED: $sg (DependencyViolation means something still uses it: investigate, don't force)" >&2
    failed=1
  fi
done
exit $failed
