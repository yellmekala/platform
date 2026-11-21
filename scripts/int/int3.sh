#!/usr/bin/env bash
# INT-3 + GW-1: full-stack login test on the platform realm. Run after scripts/int/up.sh (INT_EKA=1 for the EKA part).
# A. service tokens from the realm against ai-gateway, ops-agent and EKA: audience, tenant, roles.
# B. gateway-console OIDC authorization code + PKCE (scripted, no browser) for three console users, then the role
#    matrix on the gateway, PKCE and redirect negatives, and the console CORS origin.
# reconcile-ai only CALLS these services with realm tokens (TenantServiceTokens, scopes aud-eka-api, aud-ai-gateway,
# aud-rero-api), so its tokens are the ones minted in section A. Its own inbound API uses the audience
# `reconcile-api`, which is not a platform realm client (see the proof doc).
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
. scripts/int/lib.sh
GWC="docker compose -p platform-int-gw -f $GATEWAY_DIR/deploy/compose.yaml"
chat() {  # chat <token> <idempotency-suffix> -> status
  code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $1" -H 'Content-Type: application/json' -H "Idempotency-Key: int3:$RUN:$2" \
    -d '{"taskClass":"SUMMARY","messages":[{"role":"USER","content":"Summarise: synthetic INT-3 text, nothing sensitive."}]}'
}
tool_chat() {  # tool_chat <token> <toolName> <suffix> -> status
  code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $1" -H 'Content-Type: application/json' -H "Idempotency-Key: int3:$RUN:$3" \
    -H "X-Agent-Run-Id: int3-run-$RUN-$3" \
    -d "{\"taskClass\":\"AGENT_TOOL_STEP\",\"messages\":[{\"role\":\"USER\",\"content\":\"check health\"}],\"tools\":[{\"name\":\"$2\",\"description\":\"read-only probe\",\"parameters\":{\"type\":\"object\",\"properties\":{}}}]}"
}
RUN=$(date +%s)
FROM=$(date -u -d '-1 day' +%Y-%m-%dT%H:%M:%SZ); TO=$(date -u -d '+1 day' +%Y-%m-%dT%H:%M:%SZ)

ADM=$(admin_token)
GA=$(cc_token svc-reconcile-tenant-a "$KC_SVC_TENANT_A_SECRET" aud-ai-gateway)
GB=$(cc_token svc-reconcile-tenant-b "$KC_SVC_TENANT_B_SECRET" aud-ai-gateway)
EA=$(cc_token svc-reconcile-tenant-a "$KC_SVC_TENANT_A_SECRET" aud-eka-api)
EB=$(cc_token svc-reconcile-tenant-b "$KC_SVC_TENANT_B_SECRET" aud-eka-api)
RR=$(cc_token svc-reconcile-tenant-a "$KC_SVC_TENANT_A_SECRET" "aud-rero-api aud-ai-gateway")
OG=$(cc_token ops-agent-gateway "$KC_OPS_AGENT_GATEWAY_SECRET")
SND=$(cc_token ops-alertmanager-tenant-a "$(client_secret "$ADM" ops-alertmanager-tenant-a)")
VWA=$(cc_token ops-viewer-tenant-a "$(client_secret "$ADM" ops-viewer-tenant-a)")
VWB=$(cc_token ops-viewer-tenant-b "$(client_secret "$ADM" ops-viewer-tenant-b)")

echo "=== A. token shapes (decoded payload, sub dropped)"
for n in GA GB EA RR OG SND VWA; do printf '%-4s %s\n' $n "$(claims "${!n}")"; done
check "A0 svc tenant-a gateway token: aud, tenant, GATEWAY_CONSUMER" "ai-gateway/tenant-a/True" \
  "$(claim "$GA" "str(c['aud'])+'/'+c['tenant_id']+'/'+str('GATEWAY_CONSUMER' in c['roles'])" | tr -d "[]'")"
check "A0 ops-agent-gateway token: aud, azp, tenant" "ai-gateway/ops-agent-gateway/tenant-a" \
  "$(claim "$OG" "str(c['aud'])+'/'+c['azp']+'/'+c['tenant_id']" | tr -d "[]'")"

echo "=== A1. ai-gateway (audience ai-gateway, role GATEWAY_CONSUMER)"
check "svc tenant-a, aud ai-gateway: POST /chat"             200 "$(chat "$GA" ga)"
check "svc tenant-b, aud ai-gateway: POST /chat"             200 "$(chat "$GB" gb)"
check "ops-agent-gateway: POST /chat"                        200 "$(chat "$OG" og)"
check "reconcile-ai RERO scope (aud rero-api + ai-gateway)"  200 "$(chat "$RR" rr)"
check "eka-api audience token: POST /chat"                   401 "$(chat "$EA" ea)"
check "ops-agent audience token (sender): POST /chat"        401 "$(chat "$SND" snd)"
check "no token: POST /chat"                                 401 "$(code "$GATEWAY/api/v1/chat" -H 'Content-Type: application/json' -d '{}')"
check "tenant header spoof X-Tenant-Id"                      400 "$(code "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $GA" -H 'X-Tenant-Id: tenant-b' -H 'Content-Type: application/json' -H "Idempotency-Key: int3:$RUN:spoof" -d '{"taskClass":"SUMMARY","messages":[{"role":"USER","content":"x"}]}')"
check "tool on allow-list (ops-agent-gateway: checkHealth)"  200 "$(tool_chat "$OG" checkHealth t1)"
check "tool NOT on allow-list (ops-agent-gateway: dropTable)" 403 "$(tool_chat "$OG" dropTable t2)"
check "client not on tool allow-list (svc-reconcile-tenant-a)" 403 "$(tool_chat "$GA" checkHealth t3)"
echo "ledger rows for these requests (tenant_id|status|count):"
$GWC exec -T postgres psql -U gateway -d gateway -tAc "select tenant_id,status,count(*) from invocation_ledger where idempotency_key like 'int3:$RUN:%' group by 1,2 order by 1,2" 2>&1 | sed 's/^/  /'
INV=$(curl -s "$GATEWAY/api/v1/chat" -H "Authorization: Bearer $GA" -H 'Content-Type: application/json' -H "Idempotency-Key: int3:$RUN:ga" \
  -d '{"taskClass":"SUMMARY","messages":[{"role":"USER","content":"Summarise: synthetic INT-3 text, nothing sensitive."}]}' | jget "d.get('invocationId','')")
check "tenant-a reads its invocation"                        200 "$(code "$GATEWAY/api/v1/invocations/$INV" -H "Authorization: Bearer $GA")"
check "tenant-b reads tenant-a invocation (isolation)"       404 "$(code "$GATEWAY/api/v1/invocations/$INV" -H "Authorization: Bearer $GB")"

echo "=== A2. ops-agent (audience ops-agent; sender POST /alerts, viewer GET /runs; tenant from the token)"
check "viewer tenant-a: GET /runs"                           200 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $VWA")"
check "viewer tenant-b: GET /runs"                           200 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $VWB")"
check "sender: GET /runs (wrong role)"                       403 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $SND")"
check "gateway token (svc tenant-a): GET /runs"              401 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $GA")"
check "ops-agent-gateway token: GET /runs"                   401 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $OG")"
check "eka-api token: GET /runs"                             401 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $EA")"
check "RERO scope token (aud rero-api): GET /runs"           401 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $RR")"

echo "=== A3. EKA edge (audience eka-api; one owner per tenant client)"
if [ "$(code "$EKA_EDGE/api/v1/me")" = 401 ]; then
  check "eka-api token tenant-a: GET /me"                    200 "$(code "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $EA")"
  OA=$(curl -s "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $EA" | jget "d.get('user_id')")
  OB=$(curl -s "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $EB" | jget "d.get('user_id')")
  check "tenant-a and tenant-b get different owners"         1 "$([ -n "$OA" ] && [ "$OA" != "$OB" ] && [ "$OA" != None ] && echo 1 || echo 0)"
  check "gateway audience token: GET /me"                    401 "$(code "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $GA")"
  check "ops-agent-gateway token: GET /me"                   401 "$(code "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $OG")"
  check "ops-agent audience token: GET /me"                  401 "$(code "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $SND")"
else
  echo "SKIP EKA: edge not answering 401 on $EKA_EDGE (start with INT_EKA=1 scripts/int/up.sh)"
fi

echo "=== B. gateway-console OIDC (authorization code + PKCE S256, public client, no secret)"
CID=$(curl -fsS "$KC_HOST/admin/realms/platform/clients?clientId=gateway-console" -H "Authorization: Bearer $ADM" | jget "d[0]['id']")
curl -fsS "$KC_HOST/admin/realms/platform/clients/$CID" -H "Authorization: Bearer $ADM" | python -c "
import sys,json; c=json.load(sys.stdin)
print('client gateway-console (imported from realm-platform.json at start): public=%s standardFlow=%s directGrants=%s serviceAccounts=%s pkce=%s redirects=%s' % (c['publicClient'],c['standardFlowEnabled'],c['directAccessGrantsEnabled'],c['serviceAccountsEnabled'],c['attributes'].get('pkce.code.challenge.method'),c['redirectUris']))"
PW=$(openssl rand -hex 16)   # throwaway dev password set on the synthetic console users; never printed
for u in console-auditor-a console-reviewer-a console-operator-a; do
  UID_=$(curl -fsS "$KC_HOST/admin/realms/platform/users?username=$u&exact=true" -H "Authorization: Bearer $ADM" | jget "d[0]['id']")
  curl -fsS -X PUT "$KC_HOST/admin/realms/platform/users/$UID_/reset-password" -H "Authorization: Bearer $ADM" \
    -H 'Content-Type: application/json' -d "{\"type\":\"password\",\"value\":\"$PW\",\"temporary\":false}" >/dev/null
done
export PKCE_PASSWORD=$PW
login() { python scripts/int/pkce_login.py "$KC" "$1" "${@:2}"; }
AUD=$(login console-auditor-a); REV=$(login console-reviewer-a); OPR=$(login console-operator-a)
for n in AUD REV OPR; do
  case "${!n}" in ERR*|"") echo "login failed for $n: ${!n}";; *) printf '%-4s %s\n' $n "$(claims "${!n}")";; esac
done
check "B1 auditor login: aud, tenant, role" "ai-gateway/tenant-a/SECURITY_AUDITOR" \
  "$(claim "$AUD" "str(c['aud'])+'/'+c['tenant_id']+'/'+','.join(c['roles'])" | tr -d "[]'")"
check "B1 reviewer roles"                                    "RISK_REVIEWER" "$(claim "$REV" "','.join(c['roles'])")"
check "B1 operator roles"                                    "GATEWAY_OPERATOR" "$(claim "$OPR" "','.join(c['roles'])")"

echo "--- B2 role matrix on the gateway with the console tokens"
Q="from=$FROM&to=$TO"
check "auditor:  GET /audit/ledger"                          200 "$(code "$GATEWAY/api/v1/audit/ledger?$Q" -H "Authorization: Bearer $AUD")"
check "auditor:  GET /review-queue (read)"                   200 "$(code "$GATEWAY/api/v1/review-queue" -H "Authorization: Bearer $AUD")"
check "auditor:  GET /admin/budgets/tenant-a"                403 "$(code "$GATEWAY/api/v1/admin/budgets/tenant-a" -H "Authorization: Bearer $AUD")"
check "auditor:  POST /chat (no GATEWAY_CONSUMER)"           403 "$(chat "$AUD" audchat)"
check "reviewer: GET /review-queue"                          200 "$(code "$GATEWAY/api/v1/review-queue" -H "Authorization: Bearer $REV")"
check "reviewer: GET /audit/ledger"                          403 "$(code "$GATEWAY/api/v1/audit/ledger?$Q" -H "Authorization: Bearer $REV")"
check "reviewer: GET /admin/budgets/tenant-a"                403 "$(code "$GATEWAY/api/v1/admin/budgets/tenant-a" -H "Authorization: Bearer $REV")"
check "operator: GET /admin/budgets/tenant-a"                200 "$(code "$GATEWAY/api/v1/admin/budgets/tenant-a" -H "Authorization: Bearer $OPR")"
check "operator: GET /audit/ledger"                          403 "$(code "$GATEWAY/api/v1/audit/ledger?$Q" -H "Authorization: Bearer $OPR")"
check "operator: GET /review-queue"                          403 "$(code "$GATEWAY/api/v1/review-queue" -H "Authorization: Bearer $OPR")"
check "console token at ops-agent (aud mismatch)"            401 "$(code "$OPS/api/v1/runs" -H "Authorization: Bearer $AUD")"
if [ "$(code "$EKA_EDGE/api/v1/me")" = 401 ]; then
  check "console token at EKA edge (aud mismatch)"           401 "$(code "$EKA_EDGE/api/v1/me" -H "Authorization: Bearer $AUD")"
fi

echo "--- B3 PKCE and client negatives"
first() { echo "$1" | head -c 60; }
check "no code_challenge: authorization refused"             "ERR authorize-redirect-error invalid_request" "$(first "$(login console-auditor-a --mode no-pkce)")"
check "code_challenge_method=plain: refused"                 "ERR authorize-redirect-error invalid_request" "$(first "$(login console-auditor-a --mode plain)")"
check "unregistered redirect_uri: refused, no redirect"      "ERR authorize-400" "$(first "$(login console-auditor-a --mode bad-redirect)")"
check "wrong code_verifier: invalid_grant"                   "ERR token-400 invalid_grant" "$(first "$(login console-auditor-a --mode bad-verifier)")"
check "authorization code replay: invalid_grant"             "ERR replay-400 invalid_grant" "$(first "$(login console-auditor-a --mode replay)")"
check "wrong user password: login form again, no code"       "ERR login-200" "$(first "$(PKCE_PASSWORD=wrong-password login console-auditor-a)")"
check "password grant on gateway-console (direct grants off)" "unauthorized_client" "$(curl -s "$KC/protocol/openid-connect/token" -d grant_type=password -d client_id=gateway-console -d username=console-auditor-a --data-urlencode "password=$PW" | jget "d.get('error')")"
check "client_credentials on gateway-console (no service account)" "unauthorized_client" "$(curl -s "$KC/protocol/openid-connect/token" -d grant_type=client_credentials -d client_id=gateway-console | jget "d.get('error')")"

echo "--- B4 console origin (CORS)"
pre() { curl -s -o /dev/null -D - -X OPTIONS "$GATEWAY/api/v1/audit/ledger?$Q" -H "Origin: $1" -H 'Access-Control-Request-Method: GET' -H 'Access-Control-Request-Headers: authorization'; }
check "preflight from http://localhost:5173 allowed"         1 "$(pre http://localhost:5173 | grep -ci '^access-control-allow-origin: http://localhost:5173')"
check "preflight from http://evil.invalid refused"           0 "$(pre http://evil.invalid | grep -ci '^access-control-allow-origin')"

echo "INT-3/GW-1: pass=$PASS fail=$FAIL"
[ "$FAIL" = 0 ]
