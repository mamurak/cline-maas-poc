#!/usr/bin/env bash
# Runs the network troubleshooting prompts (prompts/*.txt) with the Cline CLI, one after another.
#
# Run it in the Dev Spaces workspace where Cline is configured with the MaaS provider and the
# Splunk MCP server (see dev/splunk/README.md, "Connect Cline"). It does not talk to the cluster.
#
# Usage: run-cline-scenarios.sh [scenario ...]      e.g. run-cline-scenarios.sh smoke NT-1 NT-4
#        (no arguments: NT-1 to NT-5)
#
# Environment:
#   CLINE_PROVIDER  provider id configured in Cline (default: openai-compatible)
#   CLINE_MODEL     model id (required), for example the MaaS model name
#   OUT_DIR         where transcripts go (default: ~/cline-runs/<UTC timestamp>)
#   TIMEOUT         seconds per scenario (default: 900)
#
# Notes:
# - One task at a time: parallel cline processes in the same ~/.cline hang.
# - Each scenario runs in its own empty working directory, so the agent cannot read the answer
#   key (README.md) from the repository.
# - Write OUT_DIR under the home directory: Dev Spaces stops idle workspaces (terminal sessions
#   do not count as activity) and /tmp is lost when the workspace stops.
# - The API key comes from the provider settings saved in Cline. Do not pass -k: it overwrites
#   the saved key.

set -uo pipefail

: "${CLINE_MODEL:?set CLINE_MODEL to the model id}"
provider="${CLINE_PROVIDER:-openai-compatible}"
timeout_s="${TIMEOUT:-900}"
out="${OUT_DIR:-$HOME/cline-runs/$(date -u +%Y%m%dT%H%M%SZ)}"
prompts="$(cd "$(dirname "$0")" && pwd)/prompts"

if [[ $# -eq 0 ]]; then
  set -- NT-1 NT-2 NT-3 NT-4 NT-5
fi

mkdir -p "$out"
echo "transcripts: $out"
for id in "$@"; do
  file="$prompts/$id.txt"
  if [[ ! -f "$file" ]]; then
    echo "$id: no prompt file $file" >&2
    continue
  fi
  workdir="$(mktemp -d -t "netops-$id-XXXXXX")"
  start=$(date +%s)
  (cd "$workdir" && timeout "$timeout_s" cline -P "$provider" -m "$CLINE_MODEL" --json \
      -c "$workdir" --retries 5 "$(cat "$file")" \
      > "$out/$id.jsonl" 2> "$out/$id.err" < /dev/null)
  rc=$?
  rmdir "$workdir" 2>/dev/null
  echo "$id exit=$rc seconds=$(( $(date +%s) - start ))" | tee -a "$out/status.txt"
done
