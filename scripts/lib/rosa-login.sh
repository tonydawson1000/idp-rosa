# shellcheck shell=bash
# Sourced by scripts that call the rosa CLI. Not executable on its own.
#
# ensure_rosa_login: makes the rosa CLI usable for the rest of the calling script. Returns 1 if it isn't.
#
# With the Red Hat service account in the environment (RHCS_CLIENT_ID / RHCS_CLIENT_SECRET, the same one
# Terraform uses), the script gets its OWN rosa login, kept in $ROSA_SA_CONFIG (exported as OCM_CONFIG for this
# script only) and created on first use. Your personal login in ~/.config/ocm is never read or replaced, so rosa
# commands you type yourself still run as you, and Red Hat's audit log names you, not the service account.
# Without the service account it falls back to your personal login.
#
# The login changes nothing in AWS or OCM; it only writes $ROSA_SA_CONFIG. For a client-credentials login that
# file can hold the client secret as well as tokens, so it's created mode 600 next to the env file. Delete it
# after rotating the secret.
# Prints nothing; the caller reports the result.
#
# rosa takes the secret only as a command-line flag, so it is briefly visible to other local users in the
# process list: fine on a single-user workstation, not on a shared host. Don't run the calling scripts with
# `bash -x` / `set -x`: the trace prints the secret.
ROSA_SA_CONFIG="${ROSA_SA_CONFIG:-$HOME/.config/idp-rosa/ocm.json}"

ensure_rosa_login() {
  if [[ -z "${RHCS_CLIENT_ID:-}" || -z "${RHCS_CLIENT_SECRET:-}" ]]; then
    rosa whoami >/dev/null 2>&1 # personal login, if any
    return
  fi
  export OCM_CONFIG="$ROSA_SA_CONFIG"
  unset OCM_KEYRING # a keyring would take precedence over OCM_CONFIG and could hold the personal login
  rosa whoami >/dev/null 2>&1 && return 0
  (
    umask 077
    mkdir -p "$(dirname "$ROSA_SA_CONFIG")"
    rosa login --client-id "$RHCS_CLIENT_ID" --client-secret "$RHCS_CLIENT_SECRET" >/dev/null 2>&1
  ) || return 1
  rosa whoami >/dev/null 2>&1
}
