# shellcheck shell=bash
# Sourced by scripts that talk to a cluster's API with `oc`. Not executable on its own.
#
# cluster_login <env>: logs in as the htpasswd cluster-admin (ADR-0008) and exports KUBECONFIG pointing at a
# private, temporary kubeconfig. Call cluster_logout from an EXIT trap: it revokes the token and deletes the file.
#
# The password never appears on a command line, in the process list or on disk:
#   - it is read from AWS Secrets Manager into a variable;
#   - curl gets it on stdin (`--config -`) and exchanges it for a short-lived OAuth token;
#   - only the token is written, to a kubeconfig under `umask 077` in a `mktemp -d` directory.
# Never run the calling scripts with `bash -x` / `set -x`: the trace would print the password and token.
#
# Refuses to continue unless the API URL belongs to the cluster named in config/<env>/cluster.yaml.
# The htpasswd login can take several minutes to start working after `make cluster-up`, so it retries.

CL_TMP=""
CL_CLUSTER=""
CL_API=""
CL_CONSOLE=""

cl_die() { echo "ERROR: $*" >&2; exit 1; }

cluster_login() {
  local env="$1" root project secret_id json user pass issuer token attempt location domain
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
  project="$(awk '$1 == "project:" { print $2; exit }' "$root/config/account.yaml")"
  CL_CLUSTER="$(awk '$1 == "cluster_name:" { print $2; exit }' "$root/config/$env/cluster.yaml")"
  [[ -n "$CL_CLUSTER" ]] || cl_die "no cluster_name in config/$env/cluster.yaml"
  secret_id="$project/$env/$CL_CLUSTER/cluster-admin"

  command -v jq >/dev/null || cl_die "jq not installed"
  command -v oc >/dev/null || cl_die "oc not installed"
  json="$(aws secretsmanager get-secret-value --secret-id "$secret_id" --query SecretString --output text 2>/dev/null)" ||
    cl_die "can't read the admin secret '$secret_id' (is the cluster up? are AWS credentials loaded?)"
  user="$(printf '%s' "$json" | jq -r .username)"
  pass="$(printf '%s' "$json" | jq -r .password)"
  CL_API="$(printf '%s' "$json" | jq -r .api_url)"
  CL_CONSOLE="$(printf '%s' "$json" | jq -r .console_url)"
  json=""

  # Guard: never act on a cluster other than the one this environment names.
  # ROSA API URLs are https://api.<cluster>.<domain>.openshiftapps.com:443.
  case "$CL_API" in
    https://api."$CL_CLUSTER".*.openshiftapps.com | https://api."$CL_CLUSTER".*.openshiftapps.com:443) ;;
    *) cl_die "admin secret points at '$CL_API', which isn't cluster '$CL_CLUSTER'; refusing" ;;
  esac
  domain="${CL_API#https://api.}"
  domain="${domain%:443}"

  issuer="$(curl -fsS --max-time 20 "$CL_API/.well-known/oauth-authorization-server" | jq -r .issuer)" ||
    cl_die "can't reach $CL_API"
  [[ -n "$issuer" && "$issuer" != null ]] || cl_die "no OAuth issuer published by $CL_API"
  # The password only ever goes to this cluster's own OAuth server.
  case "$issuer" in
    https://oauth."$domain" | https://oauth."$domain":443 | https://oauth."$domain"/*) ;;
    *) cl_die "OAuth issuer '$issuer' isn't on this cluster's domain ($domain); refusing to send the password" ;;
  esac

  token=""
  for attempt in 1 2 3 4 5 6 7 8 9 10 11 12; do
    # The challenging client answers a basic-auth request with a redirect whose fragment holds the token.
    location="$(
      printf 'user = "%s:%s"\n' "$(printf '%s' "$user" | sed 's/[\\"]/\\&/g')" "$(printf '%s' "$pass" | sed 's/[\\"]/\\&/g')" |
        curl -sS --max-time 20 --config - -o /dev/null -w '%{redirect_url}' -H 'X-CSRF-Token: 1' \
          "$issuer/oauth/authorize?response_type=token&client_id=openshift-challenging-client" 2>/dev/null
    )" || location=""
    token="$(printf '%s' "$location" | sed -n 's/.*[#&]access_token=\([^&]*\).*/\1/p')"
    [[ -n "$token" ]] && break
    echo "  login not accepted yet (attempt $attempt/12); the identity provider can take a few minutes after cluster-up..." >&2
    sleep 20
  done
  pass=""
  [[ -n "$token" ]] || cl_die "couldn't log in to $CL_CLUSTER as $user"

  CL_TMP="$(mktemp -d)"
  (
    umask 077
    # printf (a builtin) rather than a heredoc, which bash 3.2 writes to a temporary file first.
    printf '%s\n' \
      "apiVersion: v1" "kind: Config" \
      "clusters:" "  - name: $CL_CLUSTER" "    cluster:" "      server: $CL_API" \
      "contexts:" "  - name: $CL_CLUSTER" "    context:" "      cluster: $CL_CLUSTER" "      user: $user" \
      "current-context: $CL_CLUSTER" \
      "users:" "  - name: $user" "    user:" "      token: $token" >"$CL_TMP/kubeconfig"
  )
  token=""
  export KUBECONFIG="$CL_TMP/kubeconfig"
  oc whoami >/dev/null 2>&1 || cl_die "token rejected by $CL_API"
}

# Revoke the token and delete the temporary kubeconfig. Safe to call more than once.
cluster_logout() {
  if [[ -n "$CL_TMP" && -d "$CL_TMP" ]]; then
    oc logout >/dev/null 2>&1 || true
    rm -rf "$CL_TMP"
  fi
  CL_TMP=""
}
