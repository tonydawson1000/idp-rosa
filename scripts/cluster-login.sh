#!/usr/bin/env bash
# Log your shell in to an environment's cluster as the htpasswd cluster-admin (ADR-0008), without the password ever
# appearing on a command line. A `make` target can't change your shell, so this writes a private kubeconfig and
# prints the line to use it. It never touches ~/.kube/config.
#
# Usage: scripts/cluster-login.sh <login|logout> [env]
#   login   writes ${XDG_CONFIG_HOME:-~/.config}/idp-rosa/kube/<cluster>.kubeconfig (mode 0600), replacing (and
#           revoking) any earlier one, then prints `export KUBECONFIG=...`
#   logout  revokes that token and deletes the file
# The token lasts until it expires (24 hours by default), `logout`, or `make cluster-down`.
set -euo pipefail

ACTION="${1:?usage: cluster-login.sh <login|logout> [env]}"
ENV="${2:-sandbox}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -f "$ROOT/config/$ENV/cluster.yaml" ]] || { echo "ERROR: no config/$ENV/cluster.yaml" >&2; exit 1; }
CLUSTER="$(awk '$1 == "cluster_name:" { print $2; exit }' "$ROOT/config/$ENV/cluster.yaml")"
DIR="${XDG_CONFIG_HOME:-$HOME/.config}/idp-rosa/kube"
FILE="$DIR/$CLUSTER.kubeconfig"

revoke() {
  if [[ -f "$FILE" ]]; then
    KUBECONFIG="$FILE" oc logout >/dev/null 2>&1 || true
    rm -f "$FILE"
  fi
}

case "$ACTION" in
  login)
    # shellcheck source=lib/cluster-login.sh
    . "$ROOT/scripts/lib/cluster-login.sh"
    # Keep the token on success: only remove the temporary directory, don't log out.
    trap '[[ -n "$CL_TMP" ]] && rm -rf "$CL_TMP"' EXIT
    cluster_login "$ENV"
    revoke
    (
      umask 077
      mkdir -p "$DIR"
      cat "$KUBECONFIG" >"$FILE"
    )
    echo "Logged in to $CLUSTER ($CL_API) as $(oc whoami)."
    echo "Console: $CL_CONSOLE"
    echo
    echo "Use it in this shell:"
    echo "  export KUBECONFIG=\"$FILE\""
    echo "Log out (revokes the token): make cluster-logout ENV=$ENV"
    ;;
  logout)
    if [[ -f "$FILE" ]]; then
      revoke
      echo "Logged out of $CLUSTER and deleted $FILE."
    else
      echo "Not logged in to $CLUSTER (no $FILE)."
    fi
    ;;
  *) echo "ERROR: unknown action '$ACTION' (login or logout)" >&2; exit 1 ;;
esac
