#!/usr/bin/env bash
# Shared helpers for INT-2 / INT-3. Source from the platform repo root after loading .env.
# Tokens and secrets live in shell variables only: never written to disk, never printed.
KC_HOST=${KC_HOST:-http://localhost:8390}
KC=${KC:-$KC_HOST/realms/platform}
GATEWAY=${GATEWAY:-http://localhost:8380}
OPS=${OPS:-http://localhost:8395}
EKA_EDGE=${EKA_EDGE:-http://localhost:8480}

PASS=0; FAIL=0
# check "<label>" "<expected>" "<actual>"
check() {
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf 'PASS  %-62s expect %-4s got %s\n' "$1" "$2" "$3"
  else FAIL=$((FAIL+1)); printf 'FAIL  %-62s expect %-4s got %s\n' "$1" "$2" "$3"; fi
}
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
jget() { python -c "import sys,json; d=json.load(sys.stdin); print($1)"; }

# cc_token <client_id> <secret> [scope]   (client credentials) -> access token on stdout
cc_token() {
  curl -fsS "$KC/protocol/openid-connect/token" -d grant_type=client_credentials -d "client_id=$1" \
    --data-urlencode "client_secret=$2" ${3:+--data-urlencode "scope=$3"} | jget "d['access_token']"
}
# claims <jwt> -> selected decoded claims, signature dropped (sub removed)
claims() {
  python - "$1" <<'PY'
import sys, json, base64
p = sys.argv[1].split('.')[1]; p += '=' * (-len(p) % 4)
c = json.loads(base64.urlsafe_b64decode(p))
keep = ['iss', 'aud', 'azp', 'tenant_id', 'roles', 'scope']
print(json.dumps({k: c[k] for k in keep if k in c}, sort_keys=True))
PY
}
claim() {  # claim <jwt> <python expr on c>
  python - "$1" "$2" <<'PY'
import sys, json, base64
p = sys.argv[1].split('.')[1]; p += '=' * (-len(p) % 4)
c = json.loads(base64.urlsafe_b64decode(p)); print(eval(sys.argv[2]))
PY
}
# admin_token -> Keycloak master admin token (dev stack only)
admin_token() {
  curl -fsS "$KC_HOST/realms/master/protocol/openid-connect/token" -d grant_type=password -d client_id=admin-cli \
    -d username=admin --data-urlencode "password=$KC_ADMIN_PASSWORD" | jget "d['access_token']"
}
# client_secret <admin_token> <clientId> -> the client's current secret
client_secret() {
  local id
  id=$(curl -fsS "$KC_HOST/admin/realms/platform/clients?clientId=$2" -H "Authorization: Bearer $1" | jget "d[0]['id']")
  curl -fsS "$KC_HOST/admin/realms/platform/clients/$id/client-secret" -H "Authorization: Bearer $1" | jget "d['value']"
}
