#!/usr/bin/env bash
# INT-4b: seed one synthetic procedure document per tenant in the EKA edge, as that tenant's service identity.
# Each document carries a tenant-specific marker word so a cross-tenant search result is recognisable.
# Usage (platform repo root, env-b.sh sourced): bash scripts/int4/seed_eka.sh   -> prints document ids and marker words only
set -euo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
KC=http://localhost:${INT4_KC_PORT:-8590}/realms/platform
EKA=http://localhost:${INT4_EKA_PORT:-8680}
tok() { # tenant letter -> access token, audience eka-api
  local s; if [ "$1" = a ]; then s=$KC_SVC_TENANT_A_SECRET; else s=$KC_SVC_TENANT_B_SECRET; fi
  curl -fsS "$KC/protocol/openid-connect/token" -d grant_type=client_credentials -d "client_id=svc-reconcile-tenant-$1" \
    --data-urlencode "client_secret=$s" -d scope=aud-eka-api | python -c "import sys,json; print(json.load(sys.stdin)['access_token'])"
}
TMP=$(cygpath -m "$(mktemp -d)" 2>/dev/null || mktemp -d)
for t in a b; do
  M=PROCMARK$(echo "$t" | tr a-z A-Z)$RANDOM
  cat > "$TMP/fee-procedure-$t.md" <<EOF
# Bank fee procedure ($M)

Reconciliation breaks caused by a bank fee or charge: compare the ledger amount with the external statement amount,
confirm the fee advice from the bank, check the fee schedule for the counterparty, and route to manual review when the
variance is not explained by a documented fee. Marker $M belongs to tenant $t only.
EOF
  T=$(tok "$t")
  R=$(curl -s -w '\n%{http_code}' "$EKA/api/v1/documents" -H "Authorization: Bearer $T" -F "file=@$TMP/fee-procedure-$t.md;type=text/markdown")
  DOC=$(echo "$R" | head -1 | python -c "import sys,json; print(json.load(sys.stdin)['id'])")
  for _ in $(seq 1 90); do
    ST=$(curl -s "$EKA/api/v1/documents/$DOC" -H "Authorization: Bearer $T" | python -c "import sys,json; print(json.load(sys.stdin)['status'])")
    { [ "$ST" = ready ] || [ "$ST" = failed ]; } && break; sleep 2
  done
  echo "tenant-$t doc=$DOC status=$ST marker=$M"
done
rm -rf "$TMP"
