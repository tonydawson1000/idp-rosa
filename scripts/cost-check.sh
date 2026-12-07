#!/usr/bin/env bash
# READ-ONLY inventory of things in the account/region that cost money while idle.
# Use at end of day to confirm `make cluster-down` left nothing billable behind, and to spot orphans.
# Usage: scripts/cost-check.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REGION="$(awk '$1 == "region:" { print $2; exit }' "$ROOT/config/account.yaml")"
# shellcheck source=lib/rosa-login.sh
. "$ROOT/scripts/lib/rosa-login.sh"
PROJECT="$(awk '$1 == "project:" { print $2; exit }' "$ROOT/config/account.yaml")"
AWS=(aws --region "$REGION" --output table)

echo "== ROSA clusters (all, incl. pre-existing)"
# rosa needs the region explicitly; without it, it fails and looks like a login problem.
LIVE_IDS=""  # ids of clusters Red Hat still knows about; empty if rosa failed
ensure_rosa_login || true  # script-only service-account login (lib/rosa-login.sh); rosa below reports any failure
if ! out="$(AWS_REGION="$REGION" rosa list clusters 2>&1)"; then
  echo "  (rosa failed: $(printf '%s\n' "$out" | head -1))"
  echo "  (rosa needs AWS credentials, and RHCS_CLIENT_ID / RHCS_CLIENT_SECRET from the env file to log in)"
else
  printf '%s\n' "$out"
  LIVE_IDS="$(printf '%s\n' "$out" | awk 'NR > 1 { print $1 }')"
fi

echo
echo "== Running EC2 instances tagged project=$PROJECT"
"${AWS[@]}" ec2 describe-instances \
  --filters "Name=tag:project,Values=$PROJECT" "Name=instance-state-name,Values=running,pending" \
  --query 'Reservations[].Instances[].{Id:InstanceId,Type:InstanceType,AZ:Placement.AvailabilityZone,Name:Tags[?Key==`Name`]|[0].Value}'

echo
echo "== Running EC2 instances NOT tagged project=$PROJECT (pre-existing cluster or orphans)"
"${AWS[@]}" ec2 describe-instances \
  --filters "Name=instance-state-name,Values=running,pending" \
  --query "Reservations[].Instances[?!(Tags[?Key=='project' && Value=='$PROJECT'])][].{Id:InstanceId,Type:InstanceType,Name:Tags[?Key=='Name']|[0].Value}"

echo
echo "== NAT gateways (each bills hourly + per GB)"
"${AWS[@]}" ec2 describe-nat-gateways --filter "Name=state,Values=available,pending" \
  --query 'NatGateways[].{Id:NatGatewayId,Vpc:VpcId,Project:Tags[?Key==`project`]|[0].Value}'

echo
echo "== Elastic IPs (public IPv4 bills hourly; each counts against the EIP quota)"
# "Used by" comes from the attached network interface (NAT gateway, load balancer, ...).
printf '  %-16s %-10s %-28s %s\n' "IP" "Project" "Name" "Used by"
"${AWS[@]}" --output text ec2 describe-addresses \
  --query 'Addresses[].[PublicIp, Tags[?Key==`project`]|[0].Value, Tags[?Key==`Name`]|[0].Value, NetworkInterfaceId]' |
  while read -r ip project name eni; do
    used="unattached"
    if [[ "$eni" != "None" ]]; then
      used="$("${AWS[@]}" --output text ec2 describe-network-interfaces --network-interface-ids "$eni" \
        --query 'NetworkInterfaces[0].Description' 2>/dev/null || echo "$eni")"
    fi
    printf '  %-16s %-10s %-28s %s\n' "$ip" "$project" "$name" "$used"
  done

echo
echo "== Load balancers"
printf '  %-34s %-8s %-10s %-14s %s\n' "Name" "Type" "Project" "Cluster" "Vpc"
"${AWS[@]}" --output text elbv2 describe-load-balancers \
  --query 'LoadBalancers[].[LoadBalancerArn, LoadBalancerName, Type, VpcId]' |
  while read -r arn name type vpc; do
    # OpenShift-created load balancers carry the cluster name tag and the cluster's default tags.
    tags="$("${AWS[@]}" --output text elbv2 describe-tags --resource-arns "$arn" \
      --query 'TagDescriptions[0].[Tags[?Key==`project`]|[0].Value, Tags[?Key==`api.openshift.com/name`]|[0].Value]' 2>/dev/null || echo "? ?")"
    read -r project cluster <<<"$tags"
    printf '  %-34s %-8s %-10s %-14s %s\n' "$name" "$type" "$project" "$cluster" "$vpc"
  done

echo
echo "== Unattached EBS volumes"
"${AWS[@]}" ec2 describe-volumes --filters Name=status,Values=available \
  --query 'Volumes[].{Id:VolumeId,GiB:Size,Created:CreateTime}'

echo
echo "== Security groups left by deleted clusters (free, but one per cycle piles up and blocks VPC deletion)"
# ROSA HCP creates a "<cluster-id>-vpce-private-router" security group for the PrivateLink endpoint and doesn't
# always delete it with the cluster. It carries our tags, so list our ones and say which are safe to remove.
printf '  %-22s %-12s %-34s %-5s %s\n' "Id" "Cluster" "Cluster id" "ENIs" "Status"
found=0
while read -r sg cluster cid; do
  [[ -z "$sg" ]] && continue
  found=1
  enis="$("${AWS[@]}" --output text ec2 describe-network-interfaces --filters "Name=group-id,Values=$sg" \
    --query 'length(NetworkInterfaces)' 2>/dev/null || echo "?")"
  if [[ -z "$LIVE_IDS" ]]; then
    status="unknown (rosa failed)"
  elif printf '%s\n' "$LIVE_IDS" | grep -qx "$cid"; then
    status="in use (cluster exists)"
  elif [[ "$enis" != "0" ]]; then
    status="in use ($enis ENIs)"
  else
    status="LEFTOVER: safe to delete (see orphan cleanup)"
  fi
  printf '  %-22s %-12s %-34s %-5s %s\n' "$sg" "$cluster" "$cid" "$enis" "$status"
done < <("${AWS[@]}" --output text ec2 describe-security-groups \
  --filters "Name=tag:project,Values=$PROJECT" "Name=tag-key,Values=api.openshift.com/id" \
  --query 'SecurityGroups[].[GroupId, Tags[?Key==`api.openshift.com/name`]|[0].Value, Tags[?Key==`api.openshift.com/id`]|[0].Value]')
[[ "$found" == 0 ]] && echo "  (none)"

echo
echo "Expected while a cluster is up: its workers, its ingress load balancer and that load balancer's public IP."
echo "Expected after 'make cluster-down': no $PROJECT-tagged instances or load balancers, no extra public IP;"
echo "the sandbox NAT gateway + its EIP remain (persistent 20-network layer); no LEFTOVER security groups."
