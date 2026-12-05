#!/usr/bin/env bash
# End-to-end smoke checks against the running cloud-like stack (HTTPS through Caddy, trusting the local root CA in ca/).
# Prints PASS/FAIL per check, exits non-zero if any fail. Needs only python (stdlib) and docker. See smoke.py/checks.py.
set -euo pipefail
cd "$(dirname "$0")"
exec python smoke.py "$@"
