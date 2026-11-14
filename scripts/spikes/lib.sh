#!/usr/bin/env bash
# Shared helpers for the Q0 spikes. Source from the platform repo root after loading .env.
# Tokens are kept in shell variables only, never written to disk or printed.

KC=${KC:-http://localhost:8190/realms/platform}
EKA_EDGE=${EKA_EDGE:-http://localhost:8080}
GATEWAY=${GATEWAY:-http://localhost:8280}

# token <tenant a|b> "<space separated scopes>"  -> prints access token
token() {
  local t=$1 scope=$2 secret
  if [ "$t" = a ]; then secret=$KC_SVC_TENANT_A_SECRET; else secret=$KC_SVC_TENANT_B_SECRET; fi
  curl -fsS "$KC/protocol/openid-connect/token" \
    -d grant_type=client_credentials -d "client_id=svc-reconcile-tenant-$t" \
    --data-urlencode "client_secret=$secret" ${scope:+--data-urlencode "scope=$scope"} |
    python -c "import sys,json; print(json.load(sys.stdin)['access_token'])"
}

# claims <jwt> -> decoded payload with only the claims that matter; signature dropped
claims() {
  python - "$1" <<'PY'
import sys, json, base64
p = sys.argv[1].split('.')[1]; p += '=' * (-len(p) % 4)
c = json.loads(base64.urlsafe_b64decode(p))
keep = ['iss', 'aud', 'sub', 'azp', 'tenant_id', 'roles', 'scope', 'exp', 'iat']
out = {k: c[k] for k in keep if k in c}
if 'exp' in out and 'iat' in out: out['ttl_s'] = out['exp'] - out['iat']
for k in ('exp', 'iat'): out.pop(k, None)
print(json.dumps(out, sort_keys=True))
PY
}

# code <curl args...> -> HTTP status only
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
