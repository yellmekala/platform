#!/usr/bin/env bash
# INT-4b: stream the FULL log of every container of the given compose projects to clog-<name>.txt in the current
# directory (docker logs --since <start>, no tail limit) and print the line counts, so a truncated log is visible.
# Usage: collect_logs.sh <since e.g. 2026-11-19T11:00:00> <project-prefix e.g. platform-int4b> [outdir]
set -uo pipefail
SINCE=$1; PFX=$2; OUT=${3:-.}
for c in $(docker ps -a --format '{{.Names}}' | grep "^$PFX"); do
  f="$OUT/clog-${c#"$PFX"-}.txt"
  docker logs --since "$SINCE" "$c" > "$f" 2>&1
  printf '%s %s lines\n' "$f" "$(wc -l < "$f")"
done
