#!/usr/bin/env bash
# GitOps layer (ADR-0020): install or remove OpenShift GitOps and the root application on an environment's cluster.
# It's separate from the Terraform layers. Run it after `make cluster-up`; `make cluster-down` doesn't need it.
#
# Usage: scripts/gitops.sh <up|down|status> [env]
#   up      Idempotent. Applies the bootstrap from idp-gitops at the pinned commit: phase 1 installs the operator,
#           approving only the pinned version; phase 2 applies Argo CD settings, the controller's rights and the
#           admission policy that guards them, the projects and the root application; phase 3 (when Crossplane is in
#           git) applies Crossplane's runtime configuration with the AWS roles filled in (ADR-0023, ADR-0026); phase 5
#           (when the AWS VM golden path is in git) applies its EnvironmentConfig; phase 4 the Azure sign-in (and, with
#           the Azure VM golden path, its own "vm" sign-in, ADR-0027); phase 6 the Azure VM EnvironmentConfig; phase 7
#           (when Crossplane is in git) the platform settings the bucket and resource group APIs read (ADR-0029). Then
#           waits until the root application is Synced and Healthy and checks the controller's rights.
#   down    Removes the Application tree, Argo CD and the operator, and leaves everything Argo CD deployed
#           running (ADR-0019, ADR-0020). Fail-closed: lists what it will do, acts only with CONFIRM_GITOPS_DOWN=yes,
#           refuses if any Application still has a finalizer, and never deletes CRDs.
#   status  Read-only.
#
#   GITOPS_REVISION=<sha>   apply another idp-gitops commit than the pinned one (it must still be on main)
#   ALLOW_UNMERGED=yes      with GITOPS_REVISION: allow a commit that isn't on main (testing a branch)
#
# Logs in with scripts/lib/cluster-login.sh (temporary, revoked on exit). Never run with `bash -x`.
set -euo pipefail

ACTION="${1:?usage: gitops.sh <up|down|status> [env]}"
ENV="${2:-sandbox}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CFG="$ROOT/config/$ENV/gitops.yaml"
XP_CFG="$ROOT/config/$ENV/crossplane.yaml"
AZ_CFG="$ROOT/config/$ENV/azure.yaml"
VM_CFG="$ROOT/config/$ENV/aws-vm.yaml"
AZ_VM_CFG="$ROOT/config/$ENV/azure-vm.yaml"
ACCOUNT_CFG="$ROOT/config/account.yaml"

# Fixed by the OpenShift GitOps operator, not configuration.
OP_NS=openshift-gitops-operator
SUB=openshift-gitops-operator
ARGO_NS=openshift-gitops
ARGO_INSTANCE=openshift-gitops
FIELD_MANAGER=idp-gitops-bootstrap
# The only kinds each bootstrap phase may contain.
PHASE1_KINDS="Namespace OperatorGroup Subscription"
PHASE2_KINDS="ArgoCD AppProject Application Namespace ClusterRole Role RoleBinding ValidatingAdmissionPolicy ValidatingAdmissionPolicyBinding"
PHASE3_KINDS="DeploymentRuntimeConfig"
PHASE4_KINDS="ClusterProviderConfig"
CONTROLLER_SA="system:serviceaccount:$ARGO_NS:${ARGO_INSTANCE}-argocd-application-controller"
# The placeholder in the S3 provider's runtime configuration (idp-gitops bootstrap/<cluster>/crossplane/).
ROLE_ARN_PLACEHOLDER='${PROVIDER_ROLE_ARN}'
# The AWS VM golden path's providers (ADR-0026): present in crossplane/ once the VM path is in git.
EC2_ROLE_PLACEHOLDER='${EC2_PROVIDER_ROLE_ARN}'
SECRETS_ROLE_PLACEHOLDER='${SECRETS_PROVIDER_ROLE_ARN}'
VM_ENV_CONFIG=idp-aws-vm
# The placeholders in the Azure provider's sign-in (idp-gitops bootstrap/<cluster>/crossplane-azure/, ADR-0025).
AZ_SUB_PLACEHOLDER='${AZURE_SUBSCRIPTION_ID}'
AZ_TENANT_PLACEHOLDER='${AZURE_TENANT_ID}'
AZ_CLIENT_PLACEHOLDER='${AZURE_CLIENT_ID}'
# The Azure VM golden path's sign-in (ADR-0027): a second ClusterProviderConfig with its own identity's client ID.
AZ_VM_CLIENT_PLACEHOLDER='${AZURE_VM_CLIENT_ID}'
AZ_VM_ENV_CONFIG=idp-azure-vm
# The settings every team request API reads (ADR-0029): names, region and cluster.
PLATFORM_ENV_CONFIG=idp-platform
AZ_AUDIENCE="api://AzureADTokenExchange"
GUID_RE='^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'

die() { echo "ERROR: $*" >&2; exit 1; }
say() { echo "== $*"; }
cfg() { awk -v k="$1:" '$1 == k { gsub(/"/, "", $2); print $2; exit }' "$CFG"; }
xp_cfg() { awk -v k="$1:" '$1 == k { gsub(/"/, "", $2); print $2; exit }' "$XP_CFG"; }
# First value of a key in config/<env>/azure.yaml (keys are unique there; values have no spaces).
az_cfg() { awk -v k="$1:" '$1 == k { gsub(/"/, "", $2); print $2; exit }' "$AZ_CFG"; }
# First value of a key in config/<env>/aws-vm.yaml (keys are unique there), and the "key value" pairs of one of its
# top-level maps (sizes, images, disk_gb).
vm_cfg() { awk -v k="$1:" '$1 == k { gsub(/"/, "", $2); print $2; exit }' "$VM_CFG"; }
vm_map() {
  awk -v s="$1:" '$0 == s { on = 1; next } on && /^[^ #]/ { exit } on && $1 ~ /:$/ { k = $1; sub(/:$/, "", k); print k, $2 }' "$VM_CFG"
}
vm_path_in_git() { grep -rqF "$EC2_ROLE_PLACEHOLDER" "$BOOT/crossplane" 2>/dev/null; }
az_vm_path_in_git() { grep -rqF "$AZ_VM_CLIENT_PLACEHOLDER" "$BOOT/crossplane-azure" 2>/dev/null; }

# yaml_json <file>: a config file of nested maps (no lists, two-space indent, comments after " #") as JSON, all values
# strings. Enough for config/<env>/azure-vm.yaml without a YAML tool; BSD and GNU awk.
yaml_json() {
  awk '
    /^[[:space:]]*(#|$)/ { next }
    {
      line = $0; sub(/[[:space:]]+#.*$/, "", line)
      match(line, /^ */); lvl = int(RLENGTH / 2); body = substr(line, RLENGTH + 1)
      k = body; sub(/:.*$/, "", k)
      v = substr(body, index(body, ":") + 1); sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+$/, "", v)
      gsub(/^"|"$/, "", v)
      key[lvl] = k; path = key[0]; for (i = 1; i <= lvl; i++) path = path "." key[i]
      if (v != "") printf "%s\t%s\n", path, v
    }' "$1" | jq -Rn 'reduce (inputs | split("\t")) as [$p, $v] ({}; setpath($p | split("."); $v))'
}

[[ -f "$CFG" ]] || die "no GitOps config for env '$ENV' (expected config/$ENV/gitops.yaml)"

# shellcheck source=lib/cluster-login.sh
. "$ROOT/scripts/lib/cluster-login.sh"
trap cluster_logout EXIT
trap 'exit 130' INT TERM

# ---- Checks used with wait_until (functions, so no cluster data is ever pasted into shell code) -------------
wait_until() { # wait_until <seconds> <description> <command> [args...]
  local timeout="$1" what="$2" waited=0
  shift 2
  until "$@" >/dev/null 2>&1; do
    ((waited >= timeout)) && die "timed out after ${timeout}s waiting for: $what"
    sleep 10
    waited=$((waited + 10))
  done
}
get() { oc get "$@" 2>/dev/null || true; }
plans_for() { # InstallPlans that install exactly this one CSV
  oc get installplan -n "$OP_NS" -o json | jq -c --arg c "$1" '[.items[] | select(.spec.clusterServiceVersionNames == [$c])]'
}
plan_exists() { [[ "$(plans_for "$1" | jq length)" -gt 0 ]]; }
csv_succeeded() { [[ "$(get csv "$1" -n "$OP_NS" -o jsonpath='{.status.phase}')" == Succeeded ]]; }
argocd_available() { [[ "$(get argocd "$ARGO_INSTANCE" -n "$ARGO_NS" -o jsonpath='{.status.phase}')" == Available ]]; }
app_synced_healthy() {
  [[ "$(get application "$1" -n "$ARGO_NS" -o jsonpath='{.status.sync.status}/{.status.health.status}')" == Synced/Healthy ]]
}
crds_established() {
  oc wait --for=condition=Established crd/argocds.argoproj.io crd/applications.argoproj.io crd/appprojects.argoproj.io --timeout=5s
}
apps_with_finalizers() {
  oc get applications.argoproj.io,applicationsets.argoproj.io -n "$ARGO_NS" -o json 2>/dev/null |
    jq -r '.items[] | select((.metadata.finalizers // []) | length > 0) | "\(.kind)/\(.metadata.name): \(.metadata.finalizers | join(","))"'
}
root_app() { echo "${CL_CLUSTER}-root"; }
# Synced at exactly this commit (the root follows main; an older "Synced" says nothing about what main holds now).
app_synced_at() {
  [[ "$(get application "$1" -n "$ARGO_NS" -o jsonpath='{.status.sync.status}/{.status.sync.revision}')" == "Synced/$2" ]]
}
drc_crd_established() {
  oc wait --for=condition=Established crd/deploymentruntimeconfigs.pkg.crossplane.io --timeout=5s
}
crossplane_in_git() { # any Application in the Crossplane install project
  [[ -n "$(oc get applications.argoproj.io -n "$ARGO_NS" -o json |
    jq -r '.items[] | select(.spec.project == "platform-crossplane-install") | .metadata.name')" ]]
}
azure_cpc_crd_established() {
  oc wait --for=condition=Established crd/clusterproviderconfigs.azure.m.upbound.io --timeout=5s
}
# Phase 3 can start once Crossplane's kinds exist, or is not needed once the root has synced without Crossplane.
phase3_decidable() { drc_crd_established || { app_synced_at "$(root_app)" "$MAIN_HEAD" && ! crossplane_in_git; }; }
route_host() { get route "${ARGO_INSTANCE}-server" -n "$ARGO_NS" -o jsonpath='{.spec.host}'; }

# ---- Fetch and render the bootstrap ------------------------------------------------------------------------
fetch_bootstrap() {
  local repo revision path
  repo="$(cfg repo_url)"
  revision="${GITOPS_REVISION:-$(cfg revision)}"
  path="$(cfg path)"
  [[ "$revision" =~ ^[0-9a-f]{40}$ ]] ||
    die "bootstrap.revision in config/$ENV/gitops.yaml must be a full commit SHA (got '$revision')"
  SRC="$CL_TMP/idp-gitops"
  # History of main without file contents, to prove the pinned commit is on main (the git host serves commits
  # from forks by SHA too).
  git clone -q --filter=blob:none --no-checkout --single-branch --branch main "$repo" "$SRC" ||
    die "can't clone $repo"
  if ! git -C "$SRC" merge-base --is-ancestor "$revision" origin/main 2>/dev/null; then
    [[ "${ALLOW_UNMERGED:-}" == "yes" && -n "${GITOPS_REVISION:-}" ]] ||
      die "$revision is not on main of $repo (ALLOW_UNMERGED=yes with GITOPS_REVISION to test a branch)"
    echo "   WARNING: applying $revision, which is NOT on main (ALLOW_UNMERGED=yes)"
    git -C "$SRC" fetch -q origin "$revision" || die "can't fetch $revision"
  fi
  # The commit the root application must have synced before phase 3 decides whether Crossplane is in git.
  MAIN_HEAD="$(git -C "$SRC" rev-parse origin/main)"
  git -C "$SRC" -c advice.detachedHead=false checkout -q "$revision"
  BOOT="$SRC/$path"
  [[ -d "$BOOT/operator" && -d "$BOOT/argocd" ]] || die "$path in $repo@$revision has no operator/ and argocd/ folders"
  # Local manifests only: a remote base would pull unpinned content into a cluster-admin apply.
  if grep -rEln '://|git@' "$BOOT" --include='kustomization.y*ml' --include='Kustomization'; then
    die "remote kustomize bases are not allowed in $path"
  fi
  echo "   source: $repo @ ${revision:0:12} ($path)"
}

# render <folder> <allowed kinds>: renders the folder and refuses any kind the phase isn't expected to contain.
render() {
  local dir="$1" allowed="$2" out kind
  out="$CL_TMP/$(basename "$dir").yaml"
  oc kustomize "$dir" >"$out" || die "can't render $dir"
  for kind in $(awk '/^kind:/ { print $2 }' "$out" | sort -u); do
    case " $allowed " in
      *" $kind "*) ;;
      *) die "$(basename "$dir")/ contains kind '$kind'; this phase may only contain: $allowed" ;;
    esac
  done
  echo "$out"
}

# Only the Role and ClusterRole documents of a rendered file. The check below must not need the Argo CD kinds, which
# a fresh cluster doesn't have until the operator is installed; roles are built in.
rbac_documents() {
  awk '
    function flush() { if (keep) printf "%s---\n", doc; doc = ""; keep = 0 }
    /^---$/ { flush(); next }
    { doc = doc $0 "\n"; if ($0 ~ /^kind: (ClusterRole|Role)$/) keep = 1 }
    END { flush() }' "$1"
}

# Refuse roles in the bootstrap that grant wildcards, impersonation, or escalate/bind without naming the roles.
check_bootstrap_rbac() {
  local file="$1" roles bad
  roles="$CL_TMP/rbac-check.yaml"
  rbac_documents "$file" >"$roles"
  [[ -s "$roles" ]] || return 0
  bad="$(oc create --dry-run=client -o json -f "$roles" | jq -r '
    (if .kind == "List" then .items[] else . end)
    | select(.kind == "ClusterRole" or .kind == "Role") as $r
    | ($r.rules // [])[]
    | select(
        ((.verbs // []) | any(. == "*" or . == "impersonate")) or
        ((.resources // []) | any(. == "*")) or
        ((.apiGroups // []) | any(. == "*")) or
        (((.verbs // []) | any(. == "escalate" or . == "bind")) and ((.resourceNames // []) | length == 0))
      )
    | "\($r.kind)/\($r.metadata.name): \(.verbs | join(",")) on \(.resources | join(","))"')" ||
    die "can't parse the rendered RBAC in $file"
  [[ -z "$bad" ]] || die "the bootstrap grants Argo CD rights it must never have (ADR-0023): $bad"
}

# Approve the InstallPlan that installs exactly the pinned CSV, and nothing else.
install_operator() {
  local want installed plans unapproved plan pending
  want="$(get subscription "$SUB" -n "$OP_NS" -o jsonpath='{.spec.startingCSV}')"
  [[ -n "$want" ]] || die "the subscription has no startingCSV: the operator version must be pinned"
  installed="$(get subscription "$SUB" -n "$OP_NS" -o jsonpath='{.status.installedCSV}')"
  if [[ -n "$installed" && "$installed" != "$want" ]]; then
    die "operator $installed is installed but $want is pinned. Upgrades are deliberate: see docs/runbooks/gitops-up.md"
  fi
  if [[ -z "$installed" ]]; then
    say "Waiting for OLM to propose $want"
    wait_until 300 "an InstallPlan for exactly $want" plan_exists "$want"
    plans="$(plans_for "$want")"
    unapproved="$(printf '%s' "$plans" | jq -r '[.[] | select(.spec.approved == false and .spec.approval == "Manual")] | map(.metadata.name) | .[]')"
    case "$(printf '%s' "$unapproved" | grep -c . || true)" in
      0) echo "   InstallPlan for $want already approved" ;;
      1)
        plan="$unapproved"
        say "Approving InstallPlan $plan ($want)"
        oc patch installplan "$plan" -n "$OP_NS" --type merge -p '{"spec":{"approved":true}}' >/dev/null
        ;;
      *) die "more than one unapproved InstallPlan for $want: $unapproved; approve the right one by hand" ;;
    esac
  fi
  say "Waiting for operator $want"
  wait_until 600 "CSV $want to succeed" csv_succeeded "$want"
  pending="$(oc get installplan -n "$OP_NS" -o json |
    jq -r '.items[] | select(.spec.approved == false) | .spec.clusterServiceVersionNames | join(",")' | sort -u)"
  [[ -z "$pending" ]] || echo "   note: an operator upgrade is available but NOT approved: $pending"
}

check_default_project_empty() {
  local spec
  spec="$(oc get appproject default -n "$ARGO_NS" -o json |
    jq -c '[(.spec.sourceRepos // []), (.spec.destinations // []), (.spec.clusterResourceWhitelist // [])] | map(length)')"
  [[ "$spec" == "[0,0,0]" ]] || die "the 'default' project isn't empty (sourceRepos, destinations, cluster kinds = $spec)"
}

# role_arn <role> <namespace> <service account>: the role's ARN, after checking read-only that it exists and trusts
# exactly that service account. Never printed.
role_arn() {
  local role="$1" ns="$2" sa="$3" trust
  [[ "$role" =~ ^idp-[a-z0-9-]{1,50}$ ]] || die "invalid IAM role name '$role' in config/$ENV/"
  [[ "$ns" =~ ^[a-z0-9-]{1,63}$ && "$sa" =~ ^[a-z0-9-]{1,63}$ ]] || die "invalid provider namespace or service account in config/$ENV/"
  trust="$(aws iam get-role --role-name "$role" --query Role.AssumeRolePolicyDocument --output json 2>/dev/null)" ||
    die "IAM role $role not found: apply its stack first (docs/runbooks/crossplane-aws-up.md)"
  # Exactly one Allow statement, and its only subject condition is an exact match on this service account.
  printf '%s' "$trust" | jq -e --arg sub "system:serviceaccount:$ns:$sa" '
    [.Statement[] | select(.Effect == "Allow")] as $allow
    | ($allow | length) == 1
    and $allow[0].Action == "sts:AssumeRoleWithWebIdentity"
    and ([$allow[0].Condition.StringEquals // {} | to_entries[] | select(.key | endswith(":sub")) | .value] == [$sub])
    and ([$allow[0].Condition // {} | to_entries[] | select(.key != "StringEquals") | .value | keys[]
          | select(endswith(":sub"))] | length) == 0' \
    >/dev/null || die "IAM role $role doesn't trust exactly system:serviceaccount:$ns:$sa"
  echo "arn:aws:iam::${AWS_ACCOUNT}:role/${role}"
}

# Render phase 3 with the AWS providers' role ARNs filled in (ADR-0023, ADR-0026): the S3 provider always, the EC2 and
# Secrets Manager providers once the VM golden path is in git. ARNs are built from the logged-in account and config,
# checked against IAM read-only, and never printed.
render_phase3() {
  local dir="$1" out ns sa s3_arn ec2_arn="" secrets_arn="" count names expected p vm="" allowed
  [[ -f "$XP_CFG" ]] || die "Crossplane is in git but config/$ENV/crossplane.yaml doesn't exist"
  ns="$(awk '$1 == "namespace:" { print $2; exit }' "$XP_CFG")"
  sa="$(awk '$1 == "service_account:" { print $2; exit }' "$XP_CFG")"
  AWS_ACCOUNT="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" || die "can't read the AWS account"
  [[ "$AWS_ACCOUNT" =~ ^[0-9]{12}$ ]] || die "unexpected AWS account id format"
  # role_arn's die only leaves its own subshell, and this function runs inside $(...) where set -e is off: stop here.
  s3_arn="$(role_arn "$(xp_cfg role_name)" "$ns" "$sa")" || exit 1
  expected="provider-aws-s3/$sa/sts.amazonaws.com"

  out="$(render "$dir" "$PHASE3_KINDS")" || exit 1
  if grep -qF -e "$EC2_ROLE_PLACEHOLDER" -e "$SECRETS_ROLE_PLACEHOLDER" "$out"; then
    vm=yes
    [[ -f "$VM_CFG" ]] || die "the AWS VM golden path is in git but config/$ENV/aws-vm.yaml doesn't exist"
    ec2_arn="$(role_arn "$(vm_cfg ec2_provider)" "$(vm_cfg namespace)" "$(vm_cfg ec2_service_account)")" || exit 1
    secrets_arn="$(role_arn "$(vm_cfg secrets_provider)" "$(vm_cfg namespace)" "$(vm_cfg secrets_service_account)")" || exit 1
    expected="$expected
provider-aws-ec2/$(vm_cfg ec2_service_account)/sts.amazonaws.com
provider-aws-secretsmanager/$(vm_cfg secrets_service_account)/sts.amazonaws.com"
  fi
  for p in "$ROLE_ARN_PLACEHOLDER" ${vm:+"$EC2_ROLE_PLACEHOLDER" "$SECRETS_ROLE_PLACEHOLDER"}; do
    count="$(grep -cF "$p" "$out" || true)"
    [[ "$count" == 1 ]] || die "crossplane/ must contain each role placeholder exactly once (found $count of one)"
  done
  # Exactly these objects may carry a role: each provider's own runtime configuration, with the service account its
  # role trusts and the STS audience (ROSA's webhook defaults to "openshift", which the roles refuse).
  names="$(oc create --dry-run=client -o json -f "$out" | jq -r '
    (if .kind == "List" then .items[] else . end)
    | select(.spec.serviceAccountTemplate.metadata.annotations["eks.amazonaws.com/role-arn"] != null)
    | "\(.metadata.name)/\(.spec.serviceAccountTemplate.metadata.name // "")/\(.spec.serviceAccountTemplate.metadata.annotations["eks.amazonaws.com/audience"] // "")"' | sort)"
  [[ "$names" == "$(printf '%s\n' "$expected" | sort)" ]] ||
    die "role annotations must be exactly on: $(printf '%s ' $expected)(name/service account/audience)"
  # Only these runtime configurations may mount an Azure-audience token, each with the service account its managed
  # identity trusts: the Azure provider family's (ADR-0025) and, with the Azure VM golden path, its four providers'
  # (ADR-0027). None, when Azure isn't in git yet.
  names="$(oc create --dry-run=client -o json -f "$out" | jq -r --arg aud "$AZ_AUDIENCE" '
    (if .kind == "List" then .items[] else . end)
    | select(any(.spec.deploymentTemplate.spec.template.spec.volumes[]?.projected.sources[]?;
        .serviceAccountToken.audience? == $aud))
    | "\(.metadata.name)/\(.spec.serviceAccountTemplate.metadata.name // "")"')"
  if [[ -n "$names" ]]; then
    [[ -f "$AZ_CFG" ]] || die "an Azure token is mounted but config/$ENV/azure.yaml doesn't exist"
    allowed="provider-family-azure/$(az_cfg service_account)"
    if [[ -f "$AZ_VM_CFG" ]]; then
      allowed="$allowed $(yaml_json "$AZ_VM_CFG" | jq -r '.provider.service_accounts | to_entries[] | "provider-azure-\(.key)/\(.value)"' | tr '\n' ' ')"
    fi
    for p in $names; do
      case " $allowed " in
        *" $p "*) ;;
        *) die "DeploymentRuntimeConfig/service account $p may not mount an $AZ_AUDIENCE token (allowed: $allowed)" ;;
      esac
    done
  fi
  for p in "$s3_arn" ${vm:+"$ec2_arn" "$secrets_arn"}; do
    [[ "$p" =~ ^arn:aws:iam::[0-9]{12}:role/idp-[a-z0-9-]+$ ]] || die "a provider role ARN came back empty or malformed"
  done
  # Plain string replacement (no sed: the ARNs never meet a regex or the command line).
  local content
  content="$(cat "$out")"
  content="${content/"$ROLE_ARN_PLACEHOLDER"/$s3_arn}"
  if [[ -n "$vm" ]]; then
    content="${content/"$EC2_ROLE_PLACEHOLDER"/$ec2_arn}"
    content="${content/"$SECRETS_ROLE_PLACEHOLDER"/$secrets_arn}"
  fi
  printf '%s\n' "$content" >"$out"
  echo "$out"
}

# ADR-0028: the IDs of the AWS VMs this cluster made before a rebuild, so the template adopts them instead of making
# a second VM. Read-only lookups by the platform's tags, this cluster's idp:cluster tag and exact names, then strict
# checks, all or nothing per request:
#   all four found, unique and linked up  ->  "<ns>.<name>": {instance, subnet, securityGroup, egressRule, secret}
#   nothing found                          ->  no entry (the template creates the VM)
#   anything partial or duplicated         ->  "<ns>.<name>": {blocked: "<reason>"} (the template fails the request)
# Prints the map as JSON. Reasons never quote an ID, and nothing here prints one.
aws_vm_adopt_map() {
  local region="$1" vpc="$2" subnets="$3" profile_arn="$4" prefix="$5" tagf inst sgs rules secrets
  [[ "$prefix" =~ ^[a-z0-9/-]+$ ]] || die "config/$ENV/aws-vm.yaml: unexpected secret_prefix"
  tagf=(Name=tag:idp:managed-by,Values=crossplane "Name=tag:idp:env,Values=$ENV" "Name=tag:idp:cluster,Values=$CL_CLUSTER")
  inst="$(aws ec2 describe-instances --region "$region" --filters "${tagf[@]}" \
    Name=instance-state-name,Values=pending,running,stopping,stopped --output json \
    --query 'Reservations[].Instances[].{id: InstanceId, vpc: VpcId, subnet: SubnetId, profile: IamInstanceProfile.Arn,
             sgs: SecurityGroups[].GroupId, tags: Tags}' 2>/dev/null)" || die "can't look up this cluster's AWS VMs"
  sgs="$(aws ec2 describe-security-groups --region "$region" --filters "${tagf[@]}" --output json \
    --query 'SecurityGroups[].{id: GroupId, name: GroupName, vpc: VpcId, tags: Tags}' 2>/dev/null)" ||
    die "can't look up this cluster's VM security groups"
  rules="$(aws ec2 describe-security-group-rules --region "$region" --filters "${tagf[@]}" --output json \
    --query 'SecurityGroupRules[].{id: SecurityGroupRuleId, group: GroupId, egress: IsEgress, tags: Tags}' 2>/dev/null)" ||
    die "can't look up this cluster's VM security group rules"
  # Secrets pending deletion are left out (list-secrets skips them unless asked). Never GetSecretValue.
  secrets="$(aws secretsmanager list-secrets --region "$region" --filters "Key=name,Values=$prefix/" --output json \
    --query 'SecretList[].{name: Name, arn: ARN}' 2>/dev/null)" || die "can't look up the VM admin secrets"
  jq -n --argjson inst "$inst" --argjson sgs "$sgs" --argjson rules "$rules" --argjson secrets "$secrets" \
    --arg vpc "$vpc" --argjson subnets "$subnets" --arg profile "$profile_arn" --arg prefix "$prefix" '
    def tagged: map(. + {t: ((.tags // []) | map({(.Key): .Value}) | add // {})});
    ($inst // [] | tagged) as $I | ($sgs // [] | tagged) as $S | ($rules // [] | tagged) as $R | ($secrets // []) as $X |
    ([$I[], $S[], $R[]] | map(.t["idp:request"] // empty)) as $tagKeys |
    ($X | map(.name | capture("^" + $prefix + "/(?<ns>[^/]+)/(?<n>[^/]+)/admin$") | "\(.ns).\(.n)")) as $secKeys |
    [($tagKeys + $secKeys) | unique[] | . as $k |
      ($k | split(".")) as $p | ($p[0]) as $ns | ($p[1:] | join(".")) as $n | "idp-vm-\($ns)-\($n)" as $vmName |
      ($I | map(select(.t["idp:request"] == $k))) as $i |
      ($S | map(select(.t["idp:request"] == $k))) as $s |
      ($R | map(select(.t["idp:request"] == $k))) as $r |
      ($X | map(select(.name == "\($prefix)/\($ns)/\($n)/admin"))) as $x |
      ([$i, $s, $r, $x] | map(length)) as $c |
      if $c == [0, 0, 0, 0] then empty
      elif $c != [1, 1, 1, 1] then {key: $k, value: {blocked:
        "found \($c[0]) instance(s), \($c[1]) security group(s), \($c[2]) egress rule(s), \($c[3]) secret(s); expected one of each"}}
      else ($i[0]) as $vi | ($s[0]) as $vs | ($r[0]) as $vr | ($x[0]) as $vx |
        [ (if ($vi.id | test("^i-[0-9a-f]{8,17}$")) and ($vs.id | test("^sg-[0-9a-f]{8,17}$"))
              and ($vr.id | test("^sgr-[0-9a-f]{8,17}$")) and ($vx.arn | test("^arn:[a-z-]+:secretsmanager:.*:secret:" + $prefix + "/"))
           then empty else "an ID has an unexpected format" end),
          (if $vi.t.Name == $vmName and $vs.name == $vmName then empty
           else "the instance or security group is not named \($vmName)" end),
          (if $vi.vpc == $vpc and $vs.vpc == $vpc then empty else "the instance or security group is outside the platform VPC" end),
          (if ($subnets | index($vi.subnet)) != null then empty else "the instance is not in a platform private subnet" end),
          (if $vi.profile == $profile then empty else "the instance does not run as the VM instance profile" end),
          (if ($vi.sgs // [] | index($vs.id)) != null then empty else "the instance is not in the security group" end),
          (if $vr.group == $vs.id and $vr.egress == true then empty else "the egress rule is not in the security group" end)
        ] as $bad |
        if ($bad | length) > 0 then {key: $k, value: {blocked: ($bad | join("; "))}}
        else {key: $k, value: {instance: $vi.id, subnet: $vi.subnet,
          securityGroup: $vs.id, egressRule: $vr.id, secret: $vx.arn}} end
      end
    ] | from_entries' || die "couldn't build the AWS VM adoption map"
}

# Phase 5 (ADR-0026, ADR-0028): the AWS VM golden path's EnvironmentConfig, generated here from config/<env>/aws-vm.yaml
# and read-only lookups (the sandbox VPC and its private subnets by tag, the VM instance profile by name, and the IDs
# of the VMs this cluster made before a rebuild), so no account-specific ID is ever in git. The VM template reads it.
# IDs are never printed: the adoption counts and blocked requests go to $CL_TMP/phase5.adopted and phase5.blocked.
render_phase5() {
  local out region project vpc subnets profile profile_arn adopt sizes images disk k v
  region="$(awk '$1 == "region:" { print $2; exit }' "$ACCOUNT_CFG")"
  project="$(awk '$1 == "project:" { print $2; exit }' "$ACCOUNT_CFG")"
  [[ "$project" =~ ^[a-z0-9-]+$ ]] || die "config/account.yaml: project must be set"
  vpc="$(aws ec2 describe-vpcs --region "$region" --filters "Name=tag:project,Values=$project" "Name=tag:env,Values=$ENV" \
    "Name=tag:stack,Values=020-network" --query 'Vpcs[].VpcId' --output text 2>/dev/null)" || die "can't look up the $ENV VPC"
  [[ "$vpc" =~ ^vpc-[0-9a-f]{8,17}$ ]] || die "expected exactly one $ENV VPC tagged stack=020-network (apply stack 020 first)"
  subnets="$(aws ec2 describe-subnets --region "$region" --filters "Name=vpc-id,Values=$vpc" \
    "Name=tag:kubernetes.io/role/internal-elb,Values=1" --query 'Subnets[].SubnetId' --output json 2>/dev/null)" ||
    die "can't look up the $ENV private subnets"
  printf '%s' "$subnets" | jq -e 'length > 0 and all(test("^subnet-[0-9a-f]{8,17}$"))' >/dev/null ||
    die "no private subnets found in the $ENV VPC"
  profile="$(vm_cfg vm_instance)"
  profile_arn="$(aws iam get-instance-profile --instance-profile-name "$profile" --query InstanceProfile.Arn \
    --output text 2>/dev/null)" && [[ "$profile_arn" == arn:*:instance-profile/"$profile" ]] ||
    die "instance profile $profile not found: apply stack 100-crossplane-aws first (docs/runbooks/crossplane-aws-up.md)"
  # A failed lookup stops gitops-up here: an empty map is never written (fail closed, ADR-0028).
  adopt="$(aws_vm_adopt_map "$region" "$vpc" "$subnets" "$profile_arn" "$(vm_cfg secret_prefix)")" || exit 1
  jq -e 'type == "object"' <<<"$adopt" >/dev/null || die "the AWS VM adoption map isn't an object"
  jq -r 'to_entries[] | select(.value.blocked) | "\(.key | sub("[.]"; "/")): \(.value.blocked)"' <<<"$adopt" \
    >"$CL_TMP/phase5.blocked"
  jq -r '[.[] | select(.blocked | not)] | length' <<<"$adopt" >"$CL_TMP/phase5.adopted"
  sizes="{}" images="{}" disk="{}"
  while read -r k v; do sizes="$(jq -c --arg k "$k" --arg v "$v" '. + {($k): $v}' <<<"$sizes")"; done < <(vm_map sizes)
  while read -r k v; do images="$(jq -c --arg k "$k" --arg v "$v" '. + {($k): $v}' <<<"$images")"; done < <(vm_map images)
  while read -r k v; do disk="$(jq -c --arg k "$k" --argjson v "$v" '. + {($k): $v}' <<<"$disk")"; done < <(vm_map disk_gb)
  [[ "$sizes" != "{}" && "$images" != "{}" && "$(jq 'has("min") and has("max")' <<<"$disk")" == true ]] ||
    die "config/$ENV/aws-vm.yaml: sizes, images and disk_gb must be set"
  out="$CL_TMP/phase5.json"
  jq -n --arg name "$VM_ENV_CONFIG" --arg env "$ENV" --arg region "$region" --arg vpc "$vpc" --argjson subnets "$subnets" \
    --arg profile "$profile" --arg prefix "$(vm_cfg secret_prefix)" --argjson sizes "$sizes" --argjson images "$images" \
    --argjson disk "$disk" --arg cluster "$CL_CLUSTER" --argjson adopt "$adopt" '{
      apiVersion: "apiextensions.crossplane.io/v1beta1", kind: "EnvironmentConfig",
      metadata: {name: $name, labels: {"idp.internal/golden-path": "aws-vm"}},
      data: {env: $env, cluster: $cluster, region: $region, vpcId: $vpc, subnetIds: $subnets, instanceProfile: $profile,
             secretPrefix: $prefix, sizes: $sizes, images: $images, diskGb: $disk, adopt: $adopt}}' >"$out"
  echo "$out"
}

# Phase 6 (ADR-0027): the Azure VM golden path's settings, as the EnvironmentConfig its template reads: the tenant, the
# subscription (the template builds the full Azure IDs of the parts named after their parent, so a rebuild adopts
# them; ADR-0019), the password reader's object ID (the signed-in Azure user), and the VM resource group, sizes,
# images, disk, network, shutdown and placeholder key from config/<env>/azure-vm.yaml. Read-only lookups; never prints
# an ID.
render_phase6() {
  local out cfg tenant reader
  cfg="$(yaml_json "$AZ_VM_CFG")"
  [[ "$(jq -r '.secret_readers' <<<"$cfg")" == signed-in-user ]] ||
    die "config/$ENV/azure-vm.yaml: secret_readers must be signed-in-user"
  tenant="$(az account show --subscription "$ARM_SUBSCRIPTION_ID" --query tenantId -o tsv 2>/dev/null)"
  # The signed-in user is looked up in the CLI's default tenant: it must be the subscription's.
  [[ "$(az account show --query tenantId -o tsv 2>/dev/null)" == "$tenant" ]] ||
    die "the Azure CLI's default subscription is in another tenant: run 'az account set --subscription \"\$ARM_SUBSCRIPTION_ID\"'"
  reader="$(az ad signed-in-user show --query id -o tsv 2>/dev/null)" ||
    die "can't look up the signed-in Azure user (the VM password reader): sign in as a user with 'az login'"
  [[ "$tenant" =~ $GUID_RE && "$reader" =~ $GUID_RE && "$ARM_SUBSCRIPTION_ID" =~ $GUID_RE ]] ||
    die "unexpected tenant, subscription or user object ID format"
  jq -e '(.disk_gb.min | tonumber) <= (.disk_gb.max | tonumber) and (.sizes | length) > 0 and (.images | length) > 0' \
    <<<"$cfg" >/dev/null || die "config/$ENV/azure-vm.yaml: sizes, images and disk_gb (min <= max) must be set"
  out="$CL_TMP/phase6.json"
  jq --arg name "$AZ_VM_ENV_CONFIG" --arg env "$ENV" --arg location "$(az_cfg location)" \
    --arg tenant "$tenant" --arg sub "$ARM_SUBSCRIPTION_ID" --arg reader "$reader" '{
      apiVersion: "apiextensions.crossplane.io/v1beta1", kind: "EnvironmentConfig",
      metadata: {name: $name, labels: {"idp.internal/golden-path": "azure-vm"}},
      data: {env: $env, location: $location, resourceGroup: .resource_group, tenantId: $tenant, subscriptionId: $sub,
             secretReaderObjectId: $reader,
             providerConfig: .provider_config, sizes: .sizes, images: .images,
             diskGb: (.disk_gb | map_values(tonumber)), diskType: .disk_type,
             addressSpace: .network.address_space, shutdown: .shutdown,
             adminSshPublicKey: .admin_ssh_public_key}}' <<<"$cfg" >"$out"
  echo "$out"
}

# Phase 7 (ADR-0029): the platform settings the bucket and resource group APIs read, as the idp-platform
# EnvironmentConfig: the environment, cluster and AWS region, the bucket name prefix (config/<env>/crossplane.yaml)
# and, when Azure is configured, the Azure region and resource group name prefix (config/<env>/azure.yaml). The same
# prefixes the IAM role (stack 100) and Azure Policy (stack 110) enforce. No IDs, no lookups.
render_phase7() {
  local out region bucket_prefix azure="null" location group_prefix
  region="$(awk '$1 == "region:" { print $2; exit }' "$ACCOUNT_CFG")"
  [[ "$region" =~ ^[a-z]{2}-[a-z]+-[0-9]$ ]] || die "config/account.yaml: region must be set"
  bucket_prefix="$(xp_cfg bucket_prefix)"
  [[ "$bucket_prefix" =~ ^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$ ]] ||
    die "config/$ENV/crossplane.yaml: bucket_prefix must start with mlz-idp-"
  if [[ -f "$AZ_CFG" ]]; then
    location="$(az_cfg location)" group_prefix="$(az_cfg group_prefix)"
    [[ "$location" =~ ^[a-z0-9]+$ && "$group_prefix" =~ ^mlz-idp-[a-z0-9]+(-[a-z0-9]+)*$ ]] ||
      die "config/$ENV/azure.yaml: location and group_prefix (starting mlz-idp-) must be set"
    azure="$(jq -n --arg l "$location" --arg p "$group_prefix" '{location: $l, groupPrefix: $p}')"
  fi
  out="$CL_TMP/phase7.json"
  jq -n --arg name "$PLATFORM_ENV_CONFIG" --arg env "$ENV" --arg cluster "$CL_CLUSTER" --arg region "$region" \
    --arg bucket "$bucket_prefix" --argjson azure "$azure" '{
      apiVersion: "apiextensions.crossplane.io/v1beta1", kind: "EnvironmentConfig",
      metadata: {name: $name, labels: {"idp.internal/golden-path": "platform"}},
      data: ({env: $env, cluster: $cluster, aws: {region: $region, bucketPrefix: $bucket}}
             + (if $azure then {azure: $azure} else {} end))}' >"$out"
  echo "$out"
}

# Phase 4 (ADR-0025): the Azure provider's sign-in. Looks up the tenant and the managed identity's client ID read-only,
# checks the identity trusts exactly this cluster's issuer and the provider's service account, and fills in the
# placeholders. Never prints an ID.
render_phase4() {
  local dir="$1" out sub_name rg ident ns sa sub tenant client issuer fic count content objs p vm="" vm_ident vm_client want expected
  [[ -f "$AZ_CFG" ]] || die "the Azure provider is in git but config/$ENV/azure.yaml doesn't exist"
  sub_name="$(az_cfg subscription_name)" rg="$(az_cfg resource_group)" ident="$(az_cfg name)"
  ns="$(az_cfg namespace)" sa="$(az_cfg service_account)"
  [[ "$ident" =~ ^idp-[a-z0-9-]{1,60}$ && "$rg" =~ ^idp-[a-z0-9-]{1,60}$ ]] ||
    die "config/$ENV/azure.yaml: invalid identity.name or identity.resource_group"
  [[ "$ns" =~ ^[a-z0-9-]{1,63}$ && "$sa" =~ ^[a-z0-9-]{1,63}$ ]] ||
    die "config/$ENV/azure.yaml: invalid provider.namespace or provider.service_account"
  [[ "${ARM_SUBSCRIPTION_ID:-}" =~ $GUID_RE ]] ||
    die "ARM_SUBSCRIPTION_ID must be set for the Azure provider (private environment file; see docs/configuration.md)"
  command -v az >/dev/null && az account show >/dev/null 2>&1 || die "the Azure provider needs an Azure sign-in: run 'az login'"
  sub="$ARM_SUBSCRIPTION_ID"
  [[ "$(az account show --subscription "$sub" --query name -o tsv 2>/dev/null)" == "$sub_name" ]] ||
    die "ARM_SUBSCRIPTION_ID isn't the subscription named '$sub_name' (config/$ENV/azure.yaml)"
  tenant="$(az account show --subscription "$sub" --query tenantId -o tsv 2>/dev/null)"
  client="$(az identity show --subscription "$sub" -g "$rg" -n "$ident" --query clientId -o tsv 2>/dev/null)" ||
    die "managed identity $ident not found: apply stack 110-crossplane-azure first (docs/runbooks/crossplane-azure-up.md)"
  [[ "$tenant" =~ $GUID_RE && "$client" =~ $GUID_RE ]] || die "unexpected tenant or client ID format"

  # The identity must trust exactly this cluster's issuer, the provider's service account and Azure's audience.
  issuer="$(oc get authentication.config.openshift.io cluster -o jsonpath='{.spec.serviceAccountIssuer}')"
  [[ "$issuer" == https://* ]] || die "can't read this cluster's service account issuer"
  fic="$(az identity federated-credential list --subscription "$sub" -g "$rg" --identity-name "$ident" -o json 2>/dev/null)" ||
    die "can't list the federated credentials of $ident"
  printf '%s' "$fic" | jq -e --arg iss "$issuer" --arg sub "system:serviceaccount:$ns:$sa" --arg aud "$AZ_AUDIENCE" '
    length == 1 and .[0].issuer == $iss and .[0].subject == $sub and .[0].audiences == [$aud]' >/dev/null ||
    die "$ident must have exactly one federated credential, trusting this cluster's issuer, system:serviceaccount:$ns:$sa and $AZ_AUDIENCE (re-apply stack 110-crossplane-azure)"

  out="$(render "$dir" "$PHASE4_KINDS")" || exit 1
  # With the Azure VM golden path (ADR-0027): a second sign-in, "vm", with the VM providers' own identity, which must
  # trust exactly this cluster's issuer and each of their service accounts, one federated credential each.
  if grep -qF "$AZ_VM_CLIENT_PLACEHOLDER" "$out"; then
    vm=yes
    [[ -f "$AZ_VM_CFG" ]] || die "the Azure VM golden path is in git but config/$ENV/azure-vm.yaml doesn't exist"
    vm_ident="$(yaml_json "$AZ_VM_CFG" | jq -r '.identity.name')"
    [[ "$vm_ident" =~ ^idp-[a-z0-9-]{1,60}$ ]] || die "config/$ENV/azure-vm.yaml: invalid identity.name"
    vm_client="$(az identity show --subscription "$sub" -g "$rg" -n "$vm_ident" --query clientId -o tsv 2>/dev/null)" ||
      die "managed identity $vm_ident not found: apply stack 110-crossplane-azure first (docs/runbooks/crossplane-azure-up.md)"
    [[ "$vm_client" =~ $GUID_RE ]] || die "unexpected client ID format for $vm_ident"
    fic="$(az identity federated-credential list --subscription "$sub" -g "$rg" --identity-name "$vm_ident" -o json 2>/dev/null)" ||
      die "can't list the federated credentials of $vm_ident"
    want="$(yaml_json "$AZ_VM_CFG" | jq -c '[.provider.namespace as $ns | .provider.service_accounts[] | "system:serviceaccount:\($ns):\(.)"] | sort')"
    printf '%s' "$fic" | jq -e --arg iss "$issuer" --arg aud "$AZ_AUDIENCE" --argjson want "$want" '
      ([.[].subject] | sort) == $want and all(.[]; .issuer == $iss and .audiences == [$aud])' >/dev/null ||
      die "$vm_ident must have exactly one federated credential per VM provider service account in config/$ENV/azure-vm.yaml, for this cluster's issuer and $AZ_AUDIENCE (re-apply stack 110-crossplane-azure)"
  fi
  expected="azure.m.upbound.io/v1beta1/ClusterProviderConfig/default"
  [[ -z "$vm" ]] || expected="$expected,azure.m.upbound.io/v1beta1/ClusterProviderConfig/$(yaml_json "$AZ_VM_CFG" | jq -r '.provider_config')"
  for p in "$AZ_SUB_PLACEHOLDER" "$AZ_TENANT_PLACEHOLDER" "$AZ_CLIENT_PLACEHOLDER" ${vm:+"$AZ_VM_CLIENT_PLACEHOLDER"}; do
    count="$(grep -cF "$p" "$out" || true)"
    case "$p" in
      "$AZ_SUB_PLACEHOLDER" | "$AZ_TENANT_PLACEHOLDER") [[ "$count" == "$([[ -n "$vm" ]] && echo 2 || echo 1)" ]] ;;
      *) [[ "$count" == 1 ]] ;;
    esac || die "crossplane-azure/ must contain each Azure placeholder once per provider configuration (found $count)"
  done
  # oc prints one JSON document per object (or a List): -s reads them all, so every object is checked.
  objs="$(oc create --dry-run=client -o json -f "$out" 2>/dev/null | jq -rs '
    [.[] | (if .kind == "List" then .items[] else . end) | "\(.apiVersion)/\(.kind)/\(.metadata.name)"] | sort | join(",")')"
  [[ "$objs" == "$(printf '%s' "$expected" | tr ',' '\n' | sort | paste -sd, -)" ]] ||
    die "crossplane-azure/ may contain only the Azure ClusterProviderConfigs: $expected"
  # The client ID placeholders must each sit in their own provider configuration.
  oc create --dry-run=client -o json -f "$out" 2>/dev/null | jq -es --arg c "$AZ_CLIENT_PLACEHOLDER" --arg v "$AZ_VM_CLIENT_PLACEHOLDER" '
    [.[] | (if .kind == "List" then .items[] else . end)]
    | all(if .metadata.name == "default" then .spec.clientID == $c else .spec.clientID == $v end)' >/dev/null ||
    die "crossplane-azure/: ClusterProviderConfig default must use \${AZURE_CLIENT_ID} and the VM one \${AZURE_VM_CLIENT_ID}"
  # Plain string replacement: the IDs never meet a regex. (The subscription ID is on the az command lines above: an
  # identifier, not a credential.)
  content="$(cat "$out")"
  content="${content//"$AZ_SUB_PLACEHOLDER"/$sub}"
  content="${content//"$AZ_TENANT_PLACEHOLDER"/$tenant}"
  [[ -z "$vm" ]] || content="${content/"$AZ_VM_CLIENT_PLACEHOLDER"/$vm_client}"
  printf '%s\n' "${content/"$AZ_CLIENT_PLACEHOLDER"/$client}" >"$out"
  echo "$out"
}

# After the change, the controller must not hold the rights aggregated mode removes (ADR-0023). `oc auth can-i`
# answers for RBAC only; the admission policy is checked by its presence. Prints what is still held.
controller_rights_held() {
  local check verb what held=""
  for check in "escalate clusterroles" "bind clusterroles" "impersonate users" "create pods" \
    "create validatingadmissionpolicies" "patch subscriptions.operators.coreos.com" \
    "patch oauths.config.openshift.io" "create groups.user.openshift.io" "* *"; do
    verb="${check%% *}" what="${check#* }"
    if oc auth can-i "$verb" "$what" --all-namespaces --as "$CONTROLLER_SA" >/dev/null 2>&1; then
      held="$held [$check]"
    fi
  done
  oc get validatingadmissionpolicybinding idp-argocd-rbac-guardrails >/dev/null 2>&1 || held="$held [no admission policy]"
  printf '%s' "$held"
}
controller_rights_dropped() { [[ -z "$(controller_rights_held)" ]]; }

do_up() {
  local phase1 phase2 phase3 phase4 phase5 phase6 bad
  cluster_login "$ENV"
  say "Cluster $CL_CLUSTER ($CL_API)"
  fetch_bootstrap
  phase1="$(render "$BOOT/operator" "$PHASE1_KINDS")" || exit 1
  phase2="$(render "$BOOT/argocd" "$PHASE2_KINDS")" || exit 1
  check_bootstrap_rbac "$phase2"

  say "Phase 1: OpenShift GitOps operator"
  oc apply --server-side --field-manager="$FIELD_MANAGER" -f "$phase1"
  install_operator

  say "Waiting for the default Argo CD instance"
  wait_until 300 "Argo CD CRDs" crds_established
  wait_until 600 "ArgoCD $ARGO_INSTANCE to be Available" argocd_available

  say "Phase 2: Argo CD settings, projects and root application"
  # --force-conflicts: the operator and Argo CD created the instance and the default project; we take over
  # only the fields our manifests set (AppProject lists are replaced whole).
  oc apply --server-side --force-conflicts --field-manager="$FIELD_MANAGER" -f "$phase2"
  check_default_project_empty

  # Don't wait for Argo CD's next poll of git: ask it to re-read main now.
  oc annotate application "$(root_app)" -n "$ARGO_NS" argocd.argoproj.io/refresh=normal --overwrite >/dev/null 2>&1 || true

  if [[ -d "$BOOT/crossplane" ]]; then
    # Before waiting for the root: the Crossplane packages can't become healthy without their runtime configuration.
    say "Phase 3: Crossplane runtime configuration (waiting for Crossplane's kinds, or for the root to sync without it)"
    wait_until 900 "Crossplane's DeploymentRuntimeConfig kind, or $(root_app) Synced at main (${MAIN_HEAD:0:12}) without Crossplane" phase3_decidable
    if drc_crd_established >/dev/null 2>&1; then
      phase3="$(render_phase3 "$BOOT/crossplane")" || exit 1
      oc apply --server-side --field-manager="$FIELD_MANAGER" -f "$phase3" >/dev/null
      rm -f "$phase3"
      echo "   applied: $(oc get deploymentruntimeconfigs.pkg.crossplane.io -o name | tr '\n' ' ')"
    else
      echo "   Crossplane isn't in git for $CL_CLUSTER yet; skipped"
    fi
  fi

  if vm_path_in_git; then
    say "Phase 5: AWS VM golden path settings (EnvironmentConfig $VM_ENV_CONFIG)"
    [[ -f "$VM_CFG" ]] || die "the AWS VM golden path is in git but config/$ENV/aws-vm.yaml doesn't exist"
    phase5="$(render_phase5)" || exit 1
    oc apply --server-side --field-manager="$FIELD_MANAGER" -f "$phase5" >/dev/null 2>&1 ||
      { rm -f "$phase5"; die "couldn't apply EnvironmentConfig $VM_ENV_CONFIG"; }
    rm -f "$phase5"
    echo "   applied: environmentconfig.apiextensions.crossplane.io/$VM_ENV_CONFIG (IDs not shown)"
    echo "   VMs to adopt after a rebuild (ADR-0028): $(cat "$CL_TMP/phase5.adopted")"
    if [[ -s "$CL_TMP/phase5.blocked" ]]; then
      echo "   WARN: blocked requests, nothing is created for them until someone sorts them out (docs/runbooks/crossplane-aws-up.md):"
      sed 's/^/     /' "$CL_TMP/phase5.blocked"
    fi
    rm -f "$CL_TMP/phase5.blocked" "$CL_TMP/phase5.adopted"
  fi

  if [[ -d "$BOOT/crossplane-azure" ]]; then
    # Before waiting for the root: the Azure smoke test can't become healthy without the provider's sign-in.
    say "Phase 4: Azure provider sign-in (waiting for the Azure provider family's kinds)"
    wait_until 900 "the Azure ClusterProviderConfig kind (provider-family-azure installed by Argo CD)" azure_cpc_crd_established
    phase4="$(render_phase4 "$BOOT/crossplane-azure")" || exit 1
    # Errors could quote field values: show them with any ID masked.
    if ! oc apply --server-side --field-manager="$FIELD_MANAGER" -f "$phase4" >/dev/null 2>"$CL_TMP/phase4.err"; then
      sed -E 's/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/<id>/g' "$CL_TMP/phase4.err" >&2
      rm -f "$phase4" "$CL_TMP/phase4.err"
      die "couldn't apply the Azure provider's sign-in"
    fi
    rm -f "$phase4" "$CL_TMP/phase4.err"
    echo "   applied: clusterproviderconfig.azure.m.upbound.io/default$(az_vm_path_in_git && echo " and /$(yaml_json "$AZ_VM_CFG" | jq -r .provider_config)") (IDs not shown)"
  fi

  if az_vm_path_in_git; then
    say "Phase 6: Azure VM golden path settings (EnvironmentConfig $AZ_VM_ENV_CONFIG)"
    phase6="$(render_phase6)" || exit 1
    oc apply --server-side --field-manager="$FIELD_MANAGER" -f "$phase6" >/dev/null 2>&1 ||
      { rm -f "$phase6"; die "couldn't apply EnvironmentConfig $AZ_VM_ENV_CONFIG"; }
    rm -f "$phase6"
    echo "   applied: environmentconfig.apiextensions.crossplane.io/$AZ_VM_ENV_CONFIG (IDs not shown)"
  fi

  if [[ -d "$BOOT/crossplane" ]] && drc_crd_established >/dev/null 2>&1; then
    say "Phase 7: platform settings for the team request APIs (EnvironmentConfig $PLATFORM_ENV_CONFIG)"
    phase7="$(render_phase7)" || exit 1
    oc apply --server-side --field-manager="$FIELD_MANAGER" -f "$phase7" >/dev/null 2>&1 ||
      { rm -f "$phase7"; die "couldn't apply EnvironmentConfig $PLATFORM_ENV_CONFIG"; }
    rm -f "$phase7"
    echo "   applied: environmentconfig.apiextensions.crossplane.io/$PLATFORM_ENV_CONFIG"
  fi

  say "Waiting for $(root_app) to be Synced and Healthy"
  wait_until 600 "Argo CD to settle after the settings change" argocd_available
  wait_until 600 "$(root_app) Synced and Healthy" app_synced_healthy "$(root_app)"
  bad="$(apps_with_finalizers)"
  [[ -z "$bad" ]] || die "Applications must not have finalizers (ADR-0020); found: $bad"

  say "Checking the Argo CD controller's rights (ADR-0023)"
  if ! controller_rights_dropped; then
    sleep 30 # the operator reconciles the aggregated roles shortly after the settings change
    bad="$(controller_rights_held)"
    [[ -z "$bad" ]] || die "the Argo CD controller still holds rights it must not have:$bad"
  fi
  echo "   OK: no RBAC escalation, operator, cluster-configuration or user rights; admission policy in place"

  echo
  echo "GitOps is up on $CL_CLUSTER. Argo CD: https://$(route_host) (log in with OpenShift)"
}

show_status() {
  say "Operator"
  oc get subscription "$SUB" -n "$OP_NS" \
    -o custom-columns='CHANNEL:.spec.channel,PINNED:.spec.startingCSV,INSTALLED:.status.installedCSV,APPROVAL:.spec.installPlanApproval' 2>/dev/null ||
    echo "   not installed"
  oc get installplan -n "$OP_NS" -o custom-columns='PLAN:.metadata.name,CSV:.spec.clusterServiceVersionNames,APPROVED:.spec.approved' 2>/dev/null || true
  say "Argo CD"
  echo "   instance: $(get argocd "$ARGO_INSTANCE" -n "$ARGO_NS" -o jsonpath='{.status.phase}')"
  echo "   route:    $(route_host)"
  say "Applications"
  oc get applications.argoproj.io -n "$ARGO_NS" \
    -o custom-columns='NAME:.metadata.name,PROJECT:.spec.project,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISION:.status.sync.revision,FINALIZERS:.metadata.finalizers' 2>/dev/null ||
    echo "   none"
}

do_status() {
  local bad
  cluster_login "$ENV"
  say "Cluster $CL_CLUSTER ($CL_API)"
  show_status
  bad="$(apps_with_finalizers)"
  [[ -z "$bad" ]] || echo "WARNING: Applications with finalizers (not allowed, ADR-0020): $bad"
}

disable_autosync() { oc patch "$1" -n "$ARGO_NS" --type merge -p '{"spec":{"syncPolicy":null}}' >/dev/null; }
drop_finalizers() { oc patch "$1" -n "$ARGO_NS" --type merge -p '{"metadata":{"finalizers":null}}' >/dev/null; }

do_down() {
  local name csv bad
  cluster_login "$ENV"
  say "Cluster $CL_CLUSTER ($CL_API)"
  show_status

  cat <<EOF

gitops-down will, on cluster $CL_CLUSTER:
  1. turn off automated sync on the root application, then on every other Application
  2. remove ApplicationSets (keeping their Applications), so nothing can re-add finalizers
  3. remove finalizers from every Application, check again, and refuse to go on if any remain
  4. delete every Application in $ARGO_NS (what they deployed stays, unmanaged)
  5. delete every project and the Argo CD instance, then the operator
  6. clear any instance the operator can no longer clean up, remove the bootstrap's controller roles and admission
     policy, then delete the GitOps namespaces (crossplane-system and what runs in it stay)
It never deletes CRDs, and never touches what Argo CD deployed (Crossplane resources and the AWS resources behind them
stay: ADR-0019). Run \`make gitops-up\` to bring GitOps back; Argo CD then adopts what is already running.
EOF
  if [[ "${CONFIRM_GITOPS_DOWN:-}" != "yes" ]]; then
    echo
    echo "Dry run: nothing changed. Re-run with CONFIRM_GITOPS_DOWN=yes to remove GitOps from $CL_CLUSTER."
    return 0
  fi

  if oc get crd applications.argoproj.io >/dev/null 2>&1; then
    say "1. Turning off automated sync (root application first)"
    oc get application "$(root_app)" -n "$ARGO_NS" >/dev/null 2>&1 && disable_autosync "application/$(root_app)"
    for name in $(oc get applications.argoproj.io -n "$ARGO_NS" -o name); do disable_autosync "$name"; done

    say "2. Removing ApplicationSets, keeping their Applications"
    for name in $(oc get applicationsets.argoproj.io -n "$ARGO_NS" -o name 2>/dev/null); do
      oc patch "$name" -n "$ARGO_NS" --type merge \
        -p '{"metadata":{"finalizers":null},"spec":{"syncPolicy":{"preserveResourcesOnDeletion":true}}}' >/dev/null
      oc delete "$name" -n "$ARGO_NS" --cascade=orphan --wait=true --timeout=120s
    done

    say "3. Removing finalizers from Applications"
    for name in $(oc get applications.argoproj.io -n "$ARGO_NS" -o name); do drop_finalizers "$name"; done

    say "4. Deleting Applications (orphaning what they deployed)"
    for name in $(oc get applications.argoproj.io -n "$ARGO_NS" -o name); do
      # Check again immediately before each delete: a finalizer here would delete what the Application manages.
      bad="$(oc get "$name" -n "$ARGO_NS" -o jsonpath='{.metadata.finalizers}' 2>/dev/null || true)"
      [[ -z "$bad" || "$bad" == "[]" ]] || die "$name has finalizers ($bad); refusing to delete it"
      oc delete "$name" -n "$ARGO_NS" --cascade=orphan --wait=true --timeout=120s
    done

    say "5. Deleting the projects and the Argo CD instance"
    oc delete appproject --all -n "$ARGO_NS" --wait=true --timeout=120s
    # Deleted while the operator runs normally, so the operator processes the instance's cleanup finalizer.
    oc delete argocd "$ARGO_INSTANCE" -n "$ARGO_NS" --ignore-not-found --wait=true --timeout=300s ||
      echo "   note: the instance is still being cleaned up; step 7 finishes it"
  fi

  say "6. Removing the operator"
  csv="$(get subscription "$SUB" -n "$OP_NS" -o jsonpath='{.status.installedCSV}')"
  oc delete subscription "$SUB" -n "$OP_NS" --ignore-not-found
  [[ -z "$csv" ]] || oc delete csv "$csv" -n "$OP_NS" --ignore-not-found --wait=true --timeout=300s

  if oc get crd argocds.argoproj.io >/dev/null 2>&1; then
    say "7. Clearing Argo CD instances the operator can no longer clean up"
    # With the operator gone, an instance (left over, or recreated by the operator before it stopped) keeps its
    # cleanup finalizer forever and blocks the namespace. No Applications exist any more (step 4), so removing that
    # finalizer can't cascade into anything Argo CD deployed. Then remove the instance's own cluster roles.
    [[ -z "$(apps_with_finalizers)" && -z "$(oc get applications.argoproj.io -n "$ARGO_NS" -o name 2>/dev/null)" ]] ||
      die "Applications still exist in $ARGO_NS; refusing to clear instance finalizers"
    for name in $(oc get argocd -n "$ARGO_NS" -o name 2>/dev/null); do
      oc patch "$name" -n "$ARGO_NS" --type json -p '[{"op":"remove","path":"/metadata/finalizers"}]' >/dev/null 2>&1 || true
    done
    oc delete clusterrole,clusterrolebinding \
      -l "app.kubernetes.io/managed-by=$ARGO_INSTANCE,app.kubernetes.io/part-of=argocd" --ignore-not-found
  fi

  say "8. Removing the bootstrap's controller roles and admission policy (ADR-0023)"
  for name in $(oc get clusterrole -o name | grep '^clusterrole.rbac.authorization.k8s.io/idp-argocd-controller-' || true); do
    oc delete "$name" --ignore-not-found
  done
  oc delete role,rolebinding idp-argocd-controller-crossplane -n crossplane-system --ignore-not-found 2>/dev/null || true
  oc delete validatingadmissionpolicybinding,validatingadmissionpolicy idp-argocd-rbac-guardrails --ignore-not-found

  say "9. Deleting the GitOps namespaces"
  oc delete namespace "$ARGO_NS" --ignore-not-found --wait=true --timeout=300s ||
    echo "WARNING: namespace $ARGO_NS is still terminating; see docs/runbooks/gitops-down.md"
  oc delete namespace "$OP_NS" --ignore-not-found --wait=true --timeout=300s ||
    echo "WARNING: namespace $OP_NS is still terminating"

  echo
  echo "GitOps removed from $CL_CLUSTER. Kept: Argo CD and OLM CRDs, and everything Argo CD deployed (now unmanaged)."
}

case "$ACTION" in
  up) do_up ;;
  down) do_down ;;
  status) do_status ;;
  *) die "unknown action '$ACTION' (up, down or status)" ;;
esac
