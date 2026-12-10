# Security groups left by deleted ROSA HCP clusters (sourced by cost-check.sh and orphan-cleanup.sh).
#
# ROSA HCP creates a "<cluster-id>-vpce-private-router" security group for each cluster's PrivateLink endpoint and
# doesn't always delete it with the cluster. One is classified LEFTOVER only when ALL of these hold:
#   - it carries our project tag and an api.openshift.com/id tag
#   - its name is exactly "<that cluster id>-vpce-private-router"
#   - Red Hat no longer lists a cluster with that id (rosa list clusters succeeded)
#   - no network interface uses it
#
# Needs: AWS (array: aws --region ... --output table), PROJECT, LIVE_IDS ("" when rosa failed), ROSA_OK (1 or 0).
# Prints one tab-separated line per tagged group: id, cluster name, cluster id, group name, ENIs, status.
# Status is "in use (cluster exists)", "in use (<n> ENIs)", "unknown (rosa failed)", "NOT A LEFTOVER: <why>" or
# "LEFTOVER".

leftover_sg_rows() {
  local sg cluster cid name enis status
  while IFS=$'\t' read -r sg cluster cid name; do
    [[ -z "$sg" ]] && continue
    enis="$("${AWS[@]}" --output text ec2 describe-network-interfaces --filters "Name=group-id,Values=$sg" \
      --query 'length(NetworkInterfaces)' 2>/dev/null || echo "?")"
    if [[ "$ROSA_OK" != 1 ]]; then
      status="unknown (rosa failed)"
    elif printf '%s\n' "$LIVE_IDS" | grep -qx "$cid"; then
      status="in use (cluster exists)"
    elif [[ "$enis" != "0" ]]; then
      status="in use ($enis ENIs)"
    elif [[ "$name" != "$cid-vpce-private-router" ]]; then
      status="NOT A LEFTOVER: unexpected name"
    else
      status="LEFTOVER"
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$sg" "$cluster" "$cid" "$name" "$enis" "$status"
  done < <("${AWS[@]}" --output text ec2 describe-security-groups \
    --filters "Name=tag:project,Values=$PROJECT" "Name=tag-key,Values=api.openshift.com/id" \
    --query 'SecurityGroups[].[GroupId, Tags[?Key==`api.openshift.com/name`]|[0].Value, Tags[?Key==`api.openshift.com/id`]|[0].Value, GroupName]')
}
