#!/usr/bin/env bash
# Checks the rules that keep stacks independent (ADR-0030). Run by `make validate`; needs no credentials.
#
# 1. Every stack folder is 00-bootstrap or a three-digit band number and a name (NNN-name), and its `stack` tag is
#    its folder name.
# 2. A stack reads only lower-numbered stacks' state, and only stacks that exist.
# 3. No stack puts resources into a resource group another stack owns (a `data "azurerm_resource_group"` lookup).
#    Azure locks apply to everything in their scope, so a lock in one stack would block the other stack's destroy:
#    the failure seen on 2026-12-18.
# 4. Every Azure management lock has a depends_on, so Terraform creates it after, and removes it before, what it
#    protects.
#
# Usage: scripts/check-stack-boundaries.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STACKS="$ROOT/stacks"
errors=0
fail() { echo "stack boundaries: $*" >&2; errors=$((errors + 1)); }

# The number a stack name starts with, as a decimal (00-bootstrap -> 0, 030-cluster-iam -> 30).
num() { local n="${1%%-*}"; echo $((10#$n)); }

for dir in "$STACKS"/*/; do
  s="$(basename "$dir")"

  # 1. Name and tag.
  if [[ "$s" != "00-bootstrap" && ! "$s" =~ ^[0-9]{3}-[a-z0-9]+(-[a-z0-9]+)*$ ]]; then
    fail "$s: name must be NNN-name (three-digit band number, ADR-0030)"
    continue
  fi
  if [[ "$s" != "00-bootstrap" ]]; then
    tag="$(awk -F'"' '$1 ~ /^[[:space:]]*stack[[:space:]]*=[[:space:]]*$/ { print $2; exit }' "$dir/config.tf" 2>/dev/null)"
    [[ "$tag" == "$s" ]] || fail "$s: config.tf sets stack = \"$tag\", expected \"$s\""
  fi

  # 2. Remote state: lower layers only, and only stacks that exist.
  if [[ -f "$dir/remote_state.tf" ]]; then
    for ref in $(awk -F'/' '/key[[:space:]]*=/ { print $(NF-1) }' "$dir/remote_state.tf"); do
      [[ -d "$STACKS/$ref" ]] || { fail "$s: reads state of $ref, which doesn't exist"; continue; }
      [[ "$(num "$ref")" -lt "$(num "$s")" ]] || fail "$s: reads state of $ref, which isn't a lower layer"
    done
  fi

  # 3. No resources in another stack's resource group.
  if grep -q 'data "azurerm_resource_group"' "$dir"/*.tf 2>/dev/null; then
    fail "$s: looks up a resource group with data \"azurerm_resource_group\": a stack must own every group it puts resources in"
  fi

  # 4. Every lock has a depends_on inside its block.
  for f in "$dir"/*.tf; do
    [[ -f "$f" ]] || continue
    awk -v file="$s/$(basename "$f")" '
      /^resource "azurerm_management_lock"/ { inlock = 1; name = $3; found = 0; next }
      inlock && /depends_on/ { found = 1 }
      inlock && /^}/ { if (!found) print file ": lock " name " has no depends_on"; inlock = 0 }
    ' "$f" | while read -r line; do echo "stack boundaries: $line" >&2; echo x; done | grep -q x && errors=$((errors + 1))
  done
done

if [[ "$errors" -gt 0 ]]; then
  echo "stack boundaries: $errors problem(s); see ADR-0030" >&2
  exit 1
fi
echo "stack boundaries: ok"
