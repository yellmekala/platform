#!/usr/bin/env bash
# INT-2: real Alertmanager containers deliver an alert to ops-agent with an OAuth2 client-credentials token from the
# platform realm. Positive: 202 and a tenant-a run. Negative: absent/garbage/wrong-audience token 401, wrong role 403
# (direct, and through a real Alertmanager), bad client secret (token never issued). Run after scripts/int/up.sh.
set -uo pipefail
cd "$(dirname "$0")/../.."
set -a; . ./.env; set +a
. scripts/int/lib.sh
FIX=${OPS_AGENT_DIR}/src/test/resources/fixtures/alerts/provider-error-ratio.json
C="docker compose --env-file .env -f compose/int/compose.yaml"
NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
fire() {  # fire <port> <alertname>
  curl -fsS -X POST -H 'Content-Type: application/json' "http://127.0.0.1:$1/api/v2/alerts" -d "[{\"labels\":{\"alertname\":\"$2\",\"severity\":\"page\",\"owner\":\"gateway-oncall\",\"service\":\"ai-gateway\"},\"annotations\":{\"summary\":\"INT-2 synthetic alert\"},\"startsAt\":\"$NOW\"}]" >/dev/null
}
metric() { curl -fs "http://127.0.0.1:$1/metrics" | grep "^$2{integration=\"webhook\"" | awk '{s+=$2} END {print s+0}'; }
delivered() { echo $(( $(metric "$1" alertmanager_notification_requests_total) - $(metric "$1" alertmanager_notification_requests_failed_total) )); }

ADM=$(admin_token)
SND=$(cc_token ops-alertmanager-tenant-a "$(client_secret "$ADM" ops-alertmanager-tenant-a)")
VWA=$(cc_token ops-viewer-tenant-a "$(client_secret "$ADM" ops-viewer-tenant-a)")
VWB=$(cc_token ops-viewer-tenant-b "$(client_secret "$ADM" ops-viewer-tenant-b)")
WRONG=$(cc_token svc-reconcile-tenant-a "$KC_SVC_TENANT_A_SECRET" aud-ai-gateway)
echo "sender token claims:  $(claims "$SND")"
echo "viewer token claims:  $(claims "$VWA")"
echo "wrong-aud claims:     $(claims "$WRONG")"

echo "--- A. direct calls to POST /alerts (the same request Alertmanager makes)"
H=(-H 'Content-Type: application/json'); B=(--data-binary @"$FIX")
check "A1 sender token"                     202 "$(code "$OPS/alerts" -H "Authorization: Bearer $SND" "${H[@]}" "${B[@]}")"
check "A2 no token"                         401 "$(code "$OPS/alerts" "${H[@]}" "${B[@]}")"
check "A3 garbage bearer (legacy token off)" 401 "$(code "$OPS/alerts" -H 'Authorization: Bearer not-a-jwt' "${H[@]}" "${B[@]}")"
check "A4 token with audience ai-gateway"   401 "$(code "$OPS/alerts" -H "Authorization: Bearer $WRONG" "${H[@]}" "${B[@]}")"
check "A5 viewer token (wrong role)"        403 "$(code "$OPS/alerts" -H "Authorization: Bearer $VWA" "${H[@]}" "${B[@]}")"

echo "--- B. real Alertmanager containers"
fire 9394 INT2SenderAlert; fire 9395 INT2ViewerAlert; fire 9396 INT2BadSecretAlert
sleep 20
check "B1 am-sender: 1 webhook delivered, 0 failed" "1/0" "$(delivered 9394)/$(metric 9394 alertmanager_notification_requests_failed_total)"
RUNS=$(curl -fsS "$OPS/api/v1/runs" -H "Authorization: Bearer $VWA")
echo "tenant-a runs: $(echo "$RUNS" | jget "[ (r.get('alertName') or r.get('alertname') or str(r)[:80]) for r in d['runs']]")"
check "B2 run for the Alertmanager alert exists (tenant-a)" 1 "$(echo "$RUNS" | grep -c INT2SenderAlert | awk '{print ($1>0)?1:0}')"
check "B3 tenant-b viewer sees none of it"  0 "$(curl -fsS "$OPS/api/v1/runs" -H "Authorization: Bearer $VWB" | grep -c INT2SenderAlert)"
check "B4 am-viewer: delivery failed (ops-agent 403)" 1 "$(docker logs platform-int-am-viewer-1 2>&1 | grep -c 'unexpected status code 403' | awk '{print ($1>0)?1:0}')"
check "B4b am-viewer: 0 delivered, failed >= 1" "0/1" "$(delivered 9395)/$([ $(metric 9395 alertmanager_notification_requests_failed_total) -ge 1 ] && echo 1 || echo 0)"
check "B5 am-badsecret: token refused, delivery failed" 1 "$(docker logs platform-int-am-badsecret-1 2>&1 | grep -ci 'oauth2.*\(401\|unauthorized\|invalid_client\|cannot fetch token\)' | awk '{print ($1>0)?1:0}')"
check "B5b am-badsecret: 0 delivered, failed >= 1" "0/1" "$(delivered 9396)/$([ $(metric 9396 alertmanager_notification_requests_failed_total) -ge 1 ] && echo 1 || echo 0)"
check "B6 neither failed alert became a run" 0 "$(echo "$RUNS" | grep -c 'INT2ViewerAlert\|INT2BadSecretAlert')"
echo "ops-agent runs: $(echo "$RUNS" | jget "[(r['alertName'], r['status'], r.get('stopReason'), r['toolCalls']) for r in d['runs']]")"
# FAILED / JsonParseException is the stub provider's canned (non-JSON) final text; intake, auth, token to gateway and mail all worked.
echo "mail captured by Mailpit: $(curl -fs http://127.0.0.1:8326/api/v1/messages | jget "d.get('total')")"
echo "INT-2: pass=$PASS fail=$FAIL"
[ "$FAIL" = 0 ]
