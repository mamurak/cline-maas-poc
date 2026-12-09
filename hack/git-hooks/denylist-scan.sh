#!/usr/bin/env bash
# Shared scanner for the pre-commit and commit-msg hooks.
# Usage: denylist-scan.sh <label>   (text to scan on stdin)
# Exit 0 = clean, 1 = denylisted term found, 2 = denylist missing or empty.
set -uo pipefail

label="${1:-input}"
deny="$(git rev-parse --git-common-dir)/info/customer-denylist"

if [[ ! -s "$deny" ]]; then
  echo "BLOCKED: denylist $deny is missing or empty." >&2
  exit 2
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Strip comments, blank lines and trailing whitespace; split fixed strings and regexes.
grep -v -E '^[[:space:]]*(#|$)' "$deny" | sed -e 's/[[:space:]]*$//' > "$tmp/all"
grep '^re:' "$tmp/all" | sed 's/^re://' > "$tmp/regex" || true
grep -v '^re:' "$tmp/all" > "$tmp/fixed" || true

if [[ ! -s "$tmp/fixed" && ! -s "$tmp/regex" ]]; then
  echo "BLOCKED: denylist $deny has no usable entries." >&2
  exit 2
fi

cat > "$tmp/input"
: > "$tmp/hits"
[[ -s "$tmp/fixed" ]] && grep -n -a -i -F -f "$tmp/fixed" "$tmp/input" >> "$tmp/hits"
[[ -s "$tmp/regex" ]] && grep -n -a -i -E -f "$tmp/regex" "$tmp/input" >> "$tmp/hits"

if [[ -s "$tmp/hits" ]]; then
  echo "BLOCKED: customer-specific term found in $label (denylist: $deny)" >&2
  sort -t: -k1,1n -u "$tmp/hits" | sed 's/^/  /' >&2
  exit 1
fi
exit 0
