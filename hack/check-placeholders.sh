#!/usr/bin/env bash
# Finds placeholder values that are still in the rendered manifests before you apply them.
#
# Usage:
#   hack/check-placeholders.sh <kustomize-dir-or-yaml-file> [...]
#   hack/check-placeholders.sh local/overlays/04-models local/overlays/03-gateway-maas
#
# Renders each kustomize directory with `oc kustomize` (local only, no cluster access) or reads
# each YAML file, and reports lines that still contain a placeholder of this repository:
#   - angle-bracket placeholders such as <bucket-name>, <s3-endpoint>, <provider-id>
#   - example hostnames (example.com, example.org, example.net)
#   - RFC 5737 documentation addresses (192.0.2.x, 198.51.100.x, 203.0.113.x)
#   - CHANGE-ME values from the samples
#   - the example storage class block-storage (storageClassName) and the example directory
#     domain DC=example in LDAP DNs
#
# Point it at the overlay you apply (for example in local/ or your GitOps repository), not at
# the stage directories of this repository, which contain placeholders by design.
#
# Environment:
#   PLACEHOLDER_IGNORE  extended regular expression; matching lines are not reported
#                       (for example to allow a real host under example.com in a lab)
#
# Exit code: 0 no placeholders found, 1 placeholders found, 2 usage or render error.

set -uo pipefail

pattern='<[a-z][a-z0-9_.-]*>|\b[a-z0-9.-]*example\.(com|org|net)\b|\b(192\.0\.2|198\.51\.100|203\.0\.113)\.[0-9]{1,3}\b|CHANGE-ME|storageClassName: *block-storage\b|\bDC=example\b'

if [ $# -eq 0 ]; then
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
fi

found=0
for target in "$@"; do
  if [ -d "$target" ]; then
    if ! rendered=$(oc kustomize "$target" 2>&1); then
      echo "ERROR: cannot render $target:" >&2
      echo "$rendered" >&2
      exit 2
    fi
  elif [ -f "$target" ]; then
    rendered=$(cat "$target")
  else
    echo "ERROR: $target is neither a directory nor a file" >&2
    exit 2
  fi

  hits=$(printf '%s\n' "$rendered" | grep -nE "$pattern" || true)
  if [ -n "${PLACEHOLDER_IGNORE:-}" ] && [ -n "$hits" ]; then
    hits=$(printf '%s\n' "$hits" | grep -vE "$PLACEHOLDER_IGNORE" || true)
  fi

  if [ -n "$hits" ]; then
    found=1
    echo "== $target: placeholders left (line numbers of the rendered output)"
    printf '%s\n' "$hits" | sed 's/^/   /'
  else
    echo "== $target: no placeholders found"
  fi
done

exit "$found"
