#!/usr/bin/env bash
# READ-ONLY inventory of things in the account/region that cost money while idle.
# Use at end of day to confirm `make cluster-down` left nothing billable behind, and to spot orphans.
# Usage: scripts/cost-check.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REGION="$(awk '$1 == "region:" { print $2; exit }' "$ROOT/config/account.yaml")"
PROJECT="$(awk '$1 == "project:" { print $2; exit }' "$ROOT/config/account.yaml")"
AWS=(aws --region "$REGION" --output table)

echo "== ROSA clusters (all, incl. pre-existing)"
rosa list clusters 2>/dev/null || echo "  (rosa not logged in)"

echo
echo "== Running EC2 instances tagged project=$PROJECT"
"${AWS[@]}" ec2 describe-instances \
  --filters "Name=tag:project,Values=$PROJECT" "Name=instance-state-name,Values=running,pending" \
  --query 'Reservations[].Instances[].{Id:InstanceId,Type:InstanceType,AZ:Placement.AvailabilityZone,Name:Tags[?Key==`Name`]|[0].Value}'

echo
echo "== Running EC2 instances NOT tagged project=$PROJECT (pre-existing cluster or orphans)"
"${AWS[@]}" ec2 describe-instances \
  --filters "Name=instance-state-name,Values=running,pending" \
  --query "Reservations[].Instances[?!(Tags[?Key=='project' && Value=='$PROJECT'])].{Id:InstanceId,Type:InstanceType,Name:Tags[?Key=='Name']|[0].Value}"

echo
echo "== NAT gateways (each bills hourly + per GB)"
"${AWS[@]}" ec2 describe-nat-gateways --filter "Name=state,Values=available,pending" \
  --query 'NatGateways[].{Id:NatGatewayId,Vpc:VpcId,Project:Tags[?Key==`project`]|[0].Value}'

echo
echo "== Elastic IPs (public IPv4 bills hourly)"
"${AWS[@]}" ec2 describe-addresses \
  --query 'Addresses[].{Ip:PublicIp,Associated:AssociationId,Project:Tags[?Key==`project`]|[0].Value}'

echo
echo "== Load balancers"
"${AWS[@]}" elbv2 describe-load-balancers --query 'LoadBalancers[].{Name:LoadBalancerName,Type:Type,Vpc:VpcId}'

echo
echo "== Unattached EBS volumes"
"${AWS[@]}" ec2 describe-volumes --filters Name=status,Values=available \
  --query 'Volumes[].{Id:VolumeId,GiB:Size,Created:CreateTime}'

echo
echo "Expected after 'make cluster-down': no $PROJECT-tagged instances or load balancers;"
echo "the sandbox NAT gateway + its EIP remain (persistent 20-network layer)."
