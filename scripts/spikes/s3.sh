#!/usr/bin/env bash
# S-3: gateway accepts the platform service token and attributes usage to the token's tenant.
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
. scripts/spikes/lib.sh

GA=$(token a aud-ai-gateway); GB=$(token b aud-ai-gateway); EA=$(token a aud-eka-api); NA=$(token a "")
KEY="spike:s3:$(date +%s):1"
BODY='{"taskClass":"SUMMARY","messages":[{"role":"USER","content":"Summarise: synthetic spike S-3 text, no sensitive data."}]}'
H=(-H "Content-Type: application/json")

echo "token tenant-a gateway: $(claims "$GA")"
R=$(curl -s -w '\n%{http_code}' "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $GA" "${H[@]}" -H "Idempotency-Key: $KEY" -d "$BODY")
echo "1 chat tenant-a:               $(echo "$R" | tail -1)  (expect 200)"
INV=$(echo "$R" | head -1 | python -c "import sys,json; print(json.load(sys.stdin).get('invocationId',''))")
echo "2 replay same key:             $(code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $GA" "${H[@]}" -H "Idempotency-Key: $KEY" -d "$BODY")  (expect 200)"
echo "3 GET invocation as tenant-a:  $(code "$GATEWAY/api/v1/invocations/$INV" -H "Authorization: Bearer $GA")  (expect 200)"
echo "4 GET invocation as tenant-b:  $(code "$GATEWAY/api/v1/invocations/$INV" -H "Authorization: Bearer $GB")  (expect 404)"
echo "5 chat with eka-api token:     $(code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $EA" "${H[@]}" -H "Idempotency-Key: $KEY-x" -d "$BODY")  (expect 401)"
echo "6 chat with no-audience token: $(code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $NA" "${H[@]}" -H "Idempotency-Key: $KEY-y" -d "$BODY")  (expect 401)"
echo "7 chat + X-Tenant-Id header:   $(code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $GA" -H "X-Tenant-Id: tenant-b" "${H[@]}" -H "Idempotency-Key: $KEY-z" -d "$BODY")  (expect 400)"
echo "ledger rows (tenant_id|status), newest first:"
( cd "$GATEWAY_DIR/deploy" && GATEWAY_CACHE_KEY=x docker compose -p platform-gw exec -T postgres \
  psql -U gateway -d gateway -tAc "select tenant_id,status from invocation_ledger order by created_at desc limit 3" )
