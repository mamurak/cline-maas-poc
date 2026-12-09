#!/usr/bin/env bash
# Installs the customer denylist hooks (pre-commit, commit-msg) into this clone.
#
# The hooks block any commit whose added lines, file names or message match a term in
# .git/info/customer-denylist. That file is never tracked: get it from the project lead
# through an internal channel and place it there. Without it, the hooks block every commit
# (fail closed).
#
# Denylist format (one entry per line, case-insensitive):
#   plain line   fixed substring
#   re:<ERE>     extended regular expression
#   # comment    ignored
set -euo pipefail

repo="$(git rev-parse --show-toplevel)"
gitdir="$(git rev-parse --git-common-dir)"
src="$repo/hack/git-hooks"

for f in denylist-scan.sh pre-commit commit-msg; do
  install -m 0755 "$src/$f" "$gitdir/hooks/$f"
  echo "installed $gitdir/hooks/$f"
done

if [[ -s "$gitdir/info/customer-denylist" ]]; then
  n=$(grep -cvE '^[[:space:]]*(#|$)' "$gitdir/info/customer-denylist" || true)
  echo "denylist found: $gitdir/info/customer-denylist ($n entries)"
else
  echo "WARNING: $gitdir/info/customer-denylist is missing or empty."
  echo "         Commits are blocked until you add it (ask the project lead)."
fi
