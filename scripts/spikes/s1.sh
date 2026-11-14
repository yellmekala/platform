#!/usr/bin/env bash
# S-1: one realm, per-tenant service clients, scoped audiences; each service accepts only its own audience.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
. scripts/spikes/lib.sh

echo "== token shapes (decoded; signature dropped)"
for t in a b; do
  for s in "" "aud-eka-api" "aud-ai-gateway" "aud-rero-api aud-ai-gateway"; do
    echo "tenant-$t scope=[$s]: $(claims "$(token $t "$s")")"
  done
done

EA=$(token a aud-eka-api); GA=$(token a aud-ai-gateway); RA=$(token a "aud-rero-api aud-ai-gateway"); NA=$(token a "")
BODY='{"taskClass":"SUMMARY","messages":[{"role":"USER","content":"S-1 synthetic"}]}'
gw() { code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $1" -H "Content-Type: application/json" -H "Idempotency-Key: spike:s1:$(date +%s%N)" -d "$BODY"; }
eka() { code "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $1"; }

echo "== acceptance matrix (row = token, col = service)"
printf '%-28s %-10s %-10s\n' token eka-edge ai-gateway
printf '%-28s %-10s %-10s  (expect 200 / 401)\n' "aud eka-api"            "$(eka "$EA")" "$(gw "$EA")"
printf '%-28s %-10s %-10s  (expect 401 / 200)\n' "aud ai-gateway"         "$(eka "$GA")" "$(gw "$GA")"
printf '%-28s %-10s %-10s  (expect 401 / 200)\n' "aud rero-api+ai-gateway" "$(eka "$RA")" "$(gw "$RA")"
printf '%-28s %-10s %-10s  (expect 401 / 401)\n' "no audience"            "$(eka "$NA")" "$(gw "$NA")"
printf '%-28s %-10s %-10s  (expect 401 / 401)\n' "no token"               "$(code "$EKA_EDGE/api/v1/me")" "$(code "$GATEWAY/api/v1/chat" -X POST)"
