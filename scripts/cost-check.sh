#!/usr/bin/env bash
# READ-ONLY inventory of things in the account/region that cost money while idle, and of the Azure resource groups
# the platform manages.
# Use at end of day to confirm `make cluster-down` left nothing billable behind, and to spot orphans.
# Usage: scripts/cost-check.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REGION="$(awk '$1 == "region:" { print $2; exit }' "$ROOT/config/account.yaml")"
# shellcheck source=lib/rosa-login.sh
. "$ROOT/scripts/lib/rosa-login.sh"
# shellcheck source=lib/leftover-sgs.sh
. "$ROOT/scripts/lib/leftover-sgs.sh"
PROJECT="$(awk '$1 == "project:" { print $2; exit }' "$ROOT/config/account.yaml")"
AWS=(aws --region "$REGION" --output table)

echo "== ROSA clusters (all, incl. pre-existing)"
# rosa needs the region explicitly; without it, it fails and looks like a login problem.
LIVE_IDS=""  # ids of clusters Red Hat still knows about
ROSA_OK=0    # 1 once rosa answered (LIVE_IDS is then trustworthy, even if empty)
ensure_rosa_login || true  # script-only service-account login (lib/rosa-login.sh); rosa below reports any failure
if ! out="$(AWS_REGION="$REGION" rosa list clusters 2>&1)"; then
  echo "  (rosa failed: $(printf '%s\n' "$out" | head -1))"
  echo "  (rosa needs AWS credentials, and RHCS_CLIENT_ID / RHCS_CLIENT_SECRET from the env file to log in)"
else
  printf '%s\n' "$out"
  LIVE_IDS="$(printf '%s\n' "$out" | awk 'NR > 1 { print $1 }')"
  ROSA_OK=1
fi

echo
echo "== Running EC2 instances tagged project=$PROJECT"
"${AWS[@]}" ec2 describe-instances \
  --filters "Name=tag:project,Values=$PROJECT" "Name=instance-state-name,Values=running,pending" \
  --query 'Reservations[].Instances[].{Id:InstanceId,Type:InstanceType,AZ:Placement.AvailabilityZone,Name:Tags[?Key==`Name`]|[0].Value}'

echo
# Golden-path VMs (ADR-0026) carry a ttl date (YYYY-MM-DD): one past it should have been deleted by pull request.
# They are not part of the cluster: make cluster-down and sandbox-down leave them running.
echo "== Golden-path VMs (idp:managed-by=crossplane) and their ttl"
today="$(date -u +%Y-%m-%d)"
if vms="$("${AWS[@]}" ec2 describe-instances \
  --filters "Name=tag:idp:managed-by,Values=crossplane" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].[InstanceId,InstanceType,State.Name,Tags[?Key==`ttl`]|[0].Value || `none`,Tags[?Key==`idp:request`]|[0].Value || `none`]' \
  --output text 2>&1)"; then
  total=0 overdue=0
  while IFS=$'\t' read -r id type state ttl req; do
    [[ -n "$id" ]] || continue
    total=$((total + 1))
    status="ok"
    [[ "$ttl" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || status="NO TTL"
    if [[ "$status" == ok && "$ttl" < "$today" ]]; then
      status="OVERDUE: delete its request in idp-gitops"
      overdue=$((overdue + 1))
    fi
    printf '  %-21s %-11s %-8s ttl %-10s %-28s %s\n' "$id" "$type" "$state" "$ttl" "$req" "$status"
  done <<<"$vms"
  echo "  $total VM(s), $overdue overdue"
else
  echo "  WARNING: couldn't list instances: ${vms##*: }"
fi

echo
echo "== Golden-path admin secrets (idp:managed-by=crossplane), including any pending deletion"
# A secret pending deletion keeps its name reserved: a new request with the same name fails until it is gone.
if secrets="$("${AWS[@]}" secretsmanager list-secrets --include-planned-deletion \
  --filters Key=tag-key,Values=idp:managed-by Key=tag-value,Values=crossplane \
  --query 'SecretList[].[Name, DeletedDate || `-`]' --output text 2>&1)"; then
  while IFS=$'\t' read -r name deleted; do
    [[ -n "$name" ]] || continue
    state="active"
    [[ "$deleted" == "-" ]] || state="PENDING DELETION"
    printf '  %-60s %s\n' "$name" "$state"
  done <<<"$secrets"
else
  echo "  WARNING: couldn't list secrets: ${secrets##*: }"
fi

echo
echo "== Detached network interfaces (free, but they block VPC and security group deletion)"
"${AWS[@]}" ec2 describe-network-interfaces --filters "Name=status,Values=available" \
  --query 'NetworkInterfaces[].{Id:NetworkInterfaceId,Vpc:VpcId,Description:Description}'

echo
echo "== EC2 instances NOT tagged project=$PROJECT, running or stopped (pre-existing cluster or orphans)"
"${AWS[@]}" ec2 describe-instances \
  --filters "Name=instance-state-name,Values=running,pending,stopping,stopped" \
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
# Classified by scripts/lib/leftover-sgs.sh; `make orphan-cleanup` deletes the LEFTOVER ones.
printf '  %-22s %-12s %-34s %-5s %s\n' "Id" "Cluster" "Cluster id" "ENIs" "Status"
found=0
while IFS=$'\t' read -r sg cluster cid _name enis status; do
  [[ -z "$sg" ]] && continue
  found=1
  [[ "$status" == LEFTOVER ]] && status="LEFTOVER: make orphan-cleanup"
  printf '  %-22s %-12s %-34s %-5s %s\n' "$sg" "$cluster" "$cid" "$enis" "$status"
done < <(leftover_sg_rows)
[[ "$found" == 0 ]] && echo "  (none)"

# Azure (ADR-0025): the resource groups Crossplane manages, and anything inside them. Read-only; never prints an ID.
# One section per environment that has config/<env>/azure.yaml.
azure_section() {
  local cfg="$1" env sub_name prefix idrg vmcfg vmrg="" sub today
  env="$(basename "$(dirname "$cfg")")"
  sub_name="$(awk '$1 == "subscription_name:" { gsub(/"/, "", $2); print $2; exit }' "$cfg")"
  prefix="$(awk '$1 == "group_prefix:" { gsub(/"/, "", $2); print $2; exit }' "$cfg")"
  idrg="$(awk '$1 == "resource_group:" { gsub(/"/, "", $2); print $2; exit }' "$cfg")"  # stack 110's identity group
  vmcfg="$(dirname "$cfg")/azure-vm.yaml"  # stack 110's golden-path VM group, when the environment has one
  [[ -f "$vmcfg" ]] && vmrg="$(awk '$1 == "resource_group:" { gsub(/"/, "", $2); print $2; exit }' "$vmcfg")"
  echo
  echo "== Azure resource groups for $env (subscription $sub_name, groups $prefix-*)"
  sub="${ARM_SUBSCRIPTION_ID:-}"
  if ! command -v az >/dev/null 2>&1; then echo "  (skipped: az isn't installed)"; return; fi
  if [[ -z "$sub" ]]; then echo "  (skipped: ARM_SUBSCRIPTION_ID isn't set; see the Crossplane Azure up runbook)"; return; fi
  if [[ "$(az account show --subscription "$sub" --query name -o tsv 2>/dev/null)" != "$sub_name" ]]; then
    echo "  (skipped: not logged in to Azure, or ARM_SUBSCRIPTION_ID isn't the subscription named $sub_name: az login)"
    return
  fi
  today="$(date -u +%Y-%m-%d)"
  printf '  %-44s %-10s %-11s %-9s %s\n' "Group" "Location" "ttl" "Resources" "Status"
  local found=0 other=0 name loc ttl managed n status
  while IFS=$'\t' read -r name loc ttl managed; do
    [[ -z "$name" ]] && continue
    if [[ "$name" != "$prefix-"* && "$managed" != "crossplane" && "$name" != "$idrg" && "$name" != "$vmrg" ]]; then
      other=$((other + 1))
      continue
    fi
    found=1
    n="$(az resource list --subscription "$sub" -g "$name" --query 'length(@)' -o tsv 2>/dev/null || echo "?")"
    status="ok (empty groups are free)"
    [[ "$n" != "0" ]] && status="HAS RESOURCES: check what they cost (az resource list -g $name)"
    [[ "$ttl" == "None" || -z "$ttl" ]] && ttl="-"
    [[ "$ttl" != "-" && ! "$ttl" > "$today" ]] && status="TTL PASSED: delete it through git (remove the request); $status"
    [[ "$name" != "$prefix-"* ]] && status="NOT NAMED $prefix-*: investigate (the Azure policy should deny this)"
    [[ "$name" == "$idrg" ]] && status="platform identity (stack 110-crossplane-azure; managed identities are free)"
    [[ -n "$vmrg" && "$name" == "$vmrg" ]] && status="golden-path VMs (stack 110-crossplane-azure; see the VM section below)"
    printf '  %-44s %-10s %-11s %-9s %s\n' "$name" "$loc" "$ttl" "$n" "$status"
  done < <(az group list --subscription "$sub" \
    --query "[].[name, location, tags.ttl, tags.\"idp:managed-by\"]" -o tsv 2>/dev/null)
  [[ "$found" == 0 ]] && echo "  (none)"
  echo "  Other groups in the subscription (not ours; report only): $other"

  # Golden-path VMs (ADR-0027), all in stack 110's VM group. A deallocated VM still bills its disk until its request is
  # deleted; a running one bills compute until the nightly shutdown.
  local vms
  [[ -n "$vmrg" ]] || return 0
  echo
  echo "== Azure golden-path VMs (group $vmrg): size and power state"
  if ! az group show --subscription "$sub" -n "$vmrg" >/dev/null 2>&1; then
    echo "  (no group yet: stack 110-crossplane-azure not applied)"
  elif vms="$(az vm list -d --subscription "$sub" -g "$vmrg" --query "[].[name, hardwareProfile.vmSize, powerState, tags.ttl]" -o tsv 2>&1)"; then
    local vm size power n_vm=0 n_run=0
    while IFS=$'\t' read -r vm size power ttl; do
      [[ -n "$vm" ]] || continue
      n_vm=$((n_vm + 1))
      [[ "$power" == "VM running" ]] && n_run=$((n_run + 1))
      printf '  %-28s %-20s %-16s ttl %s\n' "$vm" "$size" "$power" "${ttl:--}"
    done <<<"$vms"
    echo "  $n_vm VM(s), $n_run running (deallocated VMs still bill their disk until the request is deleted)"
  else
    echo "  WARNING: couldn't list VMs"
  fi
  echo
  echo "== Azure unattached managed disks and soft-deleted key vaults (leftovers)"
  az resource list --subscription "$sub" --resource-type Microsoft.Compute/disks \
    --query "[?managedBy==null].[name, resourceGroup, sku.name]" -o tsv 2>/dev/null |
    sed 's/^/  unattached disk: /' || echo "  WARNING: couldn't list disks"
  az keyvault list-deleted --subscription "$sub" --resource-type vault --query "[].[name, properties.scheduledPurgeDate]" -o tsv 2>/dev/null |
    sed 's/^/  deleted vault (holds its name until purged): /' || echo "  WARNING: couldn't list deleted vaults"
}
for cfg in "$ROOT"/config/*/azure.yaml; do
  [[ -f "$cfg" ]] && azure_section "$cfg"
done

echo
echo "Expected while a cluster is up: its workers, its ingress load balancer and that load balancer's public IP."
echo "Expected after 'make cluster-down': no $PROJECT-tagged instances or load balancers, no extra public IP;"
echo "the sandbox NAT gateway + its EIP remain (persistent 020-network layer); no LEFTOVER security groups."
echo "Azure: groups Crossplane created stay after cluster-down (adopted on rebuild, ADR-0019); empty groups cost nothing."
