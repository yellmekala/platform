"""The smoke checks (see smoke.py for the HTTP helpers). Stdlib only."""
import base64
import hashlib
import json
import os
import re
import subprocess
import time
import urllib.parse

from smoke import (DOMAIN, HOSTS, ISSUER, Jar, dc, jwt_claims, load_env, req)

RESULTS = []


def check(name, fn):
    try:
        ok, detail = fn()
    except Exception as e:  # a failing check must not stop the run
        ok, detail = False, f"{type(e).__name__}: {e}"
    RESULTS.append((name, ok, detail))
    print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  [{detail}]" if detail else ""), flush=True)
    return ok


def url(host, path):
    return f"https://{HOSTS[host]}{path}" if host in HOSTS else f"https://{host}{path}"


def kcadm(*cmds):
    """Run kcadm.sh inside the keycloak container (the admin API is blocked on the public host, as on the ALB)."""
    env = load_env()
    script = ("/opt/keycloak/bin/kcadm.sh config credentials --server http://localhost:8080 --realm master "
              f"--user admin --password '{env['KC_ADMIN_PASSWORD']}' >/dev/null && " + " && ".join(cmds))
    rc, out, err = dc("exec", "-T", "keycloak", "sh", "-c", script)
    if rc != 0:
        raise RuntimeError(f"kcadm failed: {err.strip()[-200:]}")
    return out


KC = "/opt/keycloak/bin/kcadm.sh"


def client_secret(client_id):
    out = kcadm(f"{KC} get clients -r platform -q clientId={client_id} --fields id")
    cid = json.loads(out)[0]["id"]
    return json.loads(kcadm(f"{KC} get clients/{cid}/client-secret -r platform"))["value"]


def prepare_user(username, password):
    kcadm(f"{KC} set-password -r platform --username {username} --new-password '{password}'",
          f"{KC} update users/$({KC} get users -r platform -q username={username} --fields id --format csv --noquotes)"
          " -r platform -s 'requiredActions=[]'")


def client_token(client_id, secret, scope=None):
    body = {"grant_type": "client_credentials", "client_id": client_id, "client_secret": secret}
    if scope:
        body["scope"] = scope
    s, _, b = req("POST", url("auth", "/realms/platform/protocol/openid-connect/token"), body=body)
    if s != 200:
        raise RuntimeError(f"token for {client_id}: HTTP {s} {b[:120]}")
    return json.loads(b)["access_token"]


def user_token(client_id, redirect_uri, username, password):
    """Authorization code + PKCE S256 through the public URLs, as the browser UIs do."""
    verifier = base64.urlsafe_b64encode(os.urandom(40)).decode().rstrip("=")
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
    jar = Jar()
    q = urllib.parse.urlencode({"client_id": client_id, "redirect_uri": redirect_uri, "response_type": "code",
                                "scope": "openid", "state": "s1", "code_challenge": challenge,
                                "code_challenge_method": "S256"})
    s, _, html = req("GET", url("auth", "/realms/platform/protocol/openid-connect/auth?" + q), jar=jar)
    m = re.search(r'action="([^"]+)"', html)
    if s != 200 or not m:
        raise RuntimeError(f"login page: HTTP {s}")
    action = m.group(1).replace("&amp;", "&")
    s, h, b = req("POST", action, body={"username": username, "password": password}, jar=jar)
    loc = h.get("location", "")
    if s != 302 or not loc.startswith(redirect_uri):
        raise RuntimeError(f"login: HTTP {s} location={loc[:80]} {re.sub('<[^>]+>', ' ', b)[:100]}")
    code = urllib.parse.parse_qs(urllib.parse.urlsplit(loc).query)["code"][0]
    s, _, b = req("POST", url("auth", "/realms/platform/protocol/openid-connect/token"),
                  body={"grant_type": "authorization_code", "client_id": client_id, "code": code,
                        "redirect_uri": redirect_uri, "code_verifier": verifier})
    if s != 200:
        raise RuntimeError(f"code exchange: HTTP {s} {b[:120]}")
    return json.loads(b)["access_token"]


def bearer(tok):
    return {"Authorization": f"Bearer {tok}"}


def both(a, b):
    return a[0] and b[0], a[1] + "; " + b[1]


def page(host, path):
    s, h, b = req("GET", url(host, path))
    html = re.search(r"<app-root|<div id=\"root\"|<html|<!doctype", b, re.I) is not None
    return s == 200 and "text/html" in h.get("content-type", "") and html, f"{host}{path} HTTP {s}"


def multipart_note(text):
    crlf = chr(13) + chr(10)
    return (f"--XX{crlf}Content-Disposition: form-data; name=\"file\"; filename=\"note.txt\"{crlf}"
            f"Content-Type: text/plain{crlf}{crlf}{text}{crlf}--XX--{crlf}")


def run():
    env = load_env()
    t0 = time.time()
    st = {}

    # ---------------------------------------------------------------- 1. hosts over HTTPS
    def hosts_ok():
        bad = []
        for name, path in (("reconcile", "/"), ("eka", "/"), ("gateway", "/"), ("auth", "/realms/platform"),
                           ("agent", "/actuator/health/liveness")):
            s, _, _ = req("GET", url(name, path))
            if s != 200:
                bad.append(f"{name}{path}={s}")
        return not bad, ", ".join(bad) or "5 hosts answer; certificate verified against Caddy's root CA"

    check("1a all 5 hosts respond over HTTPS (verified TLS)", hosts_ok)

    def landing():
        s, h, b = req("GET", f"https://{DOMAIN}/")
        return s == 200 and "ReconcileAI" in b and "text/html" in h.get("content-type", ""), f"HTTP {s}"

    check("1b apex serves the landing page", landing)

    # ---------------------------------------------------------------- 2. Keycloak proxy settings
    def discovery():
        s, _, b = req("GET", url("auth", "/realms/platform/.well-known/openid-configuration"))
        d = json.loads(b)
        pre = f"https://{HOSTS['auth']}/"
        urls_ok = all(d[k].startswith(pre) for k in ("authorization_endpoint", "token_endpoint", "jwks_uri"))
        return s == 200 and d["issuer"] == ISSUER and urls_ok, f"issuer={d['issuer']}"

    check("2 Keycloak discovery issuer is exactly https://auth.attestlab.localhost/realms/platform; endpoints https",
          discovery)

    # ---------------------------------------------------------------- 3. UIs and auth config
    check("3a reconcile UI index + deep link /breaks/1",
          lambda: both(page("reconcile", "/"), page("reconcile", "/breaks/1")))
    check("3b eka UI index + deep link /documents", lambda: both(page("eka", "/"), page("eka", "/documents")))
    check("3c gateway console index + deep link /console/audit",
          lambda: both(page("gateway", "/"), page("gateway", "/console/audit")))

    def authcfg():
        out = []
        for host, cid in (("reconcile", "reconcile-ui"), ("eka", "eka-ui")):
            s, _, b = req("GET", url(host, "/api/v1/auth/config"))
            d = json.loads(b)
            out.append(s == 200 and d.get("issuer") == ISSUER and d.get("clientId") == cid and d.get("mode") == "oidc")
        s, _, b = req("GET", url("gateway", "/console-config.js"))
        out.append(s == 200 and f'"oidcIssuer":"{ISSUER}"' in b and '"oidcClientId":"gateway-console"' in b)
        return all(out), f"reconcile/eka/gateway = {out}"

    check("3d auth-config endpoints return the localhost issuer and the right client ids", authcfg)

    # ---------------------------------------------------------------- tokens
    pw = env["DEMO_USER_PASSWORD"]
    try:
        prepare_user("demo-analyst-tenant-a", pw)
        st["gw"] = client_token("svc-reconcile-tenant-a", env["KC_SVC_TENANT_A_SECRET"], "aud-ai-gateway")
        st["eka"] = client_token("svc-reconcile-tenant-a", env["KC_SVC_TENANT_A_SECRET"], "aud-eka-api")
        st["ops"] = client_token("ops-viewer-tenant-a", client_secret("ops-viewer-tenant-a"))
        st["rec"] = user_token("reconcile-ui", f"https://{HOSTS['reconcile']}/auth/callback",
                               "demo-analyst-tenant-a", pw)
        tok_err = None
    except Exception as e:
        tok_err = f"{type(e).__name__}: {e}"
    check("5-setup tokens: service clients (client-credentials) + demo analyst (auth code + PKCE)",
          lambda: (tok_err is None, tok_err or "4 tokens obtained through https://auth.attestlab.localhost"))
    if tok_err:
        return finish(t0)

    # ---------------------------------------------------------------- 4. forwarded headers
    def reconcile_location():
        body = json.dumps({"breakReference": f"SMOKE-{int(time.time())}", "ledgerAmount": "100.00",
                           "externalAmount": "90.00", "currency": "USD"})
        s, h, b = req("POST", url("reconcile", "/api/v1/breaks"),
                      headers={**bearer(st["rec"]), "Content-Type": "application/json"}, body=body)
        loc = h.get("location", "")
        if s == 201:
            st["break_id"] = json.loads(b)["id"]
        return s == 201 and loc.startswith(f"https://{HOSTS['reconcile']}/api/v1/breaks/"), f"HTTP {s} Location={loc}"

    check("4a reconcile: POST /api/v1/breaks Location is https + public host (ForwardedHeaderFilter)", reconcile_location)

    def echo():
        s, _, b = req("GET", url(f"echo.{DOMAIN}", "/"))
        low = b.lower()
        ok = (s == 200 and "x-forwarded-proto: https" in low and f"x-forwarded-host: echo.{DOMAIN}" in low
              and "x-forwarded-for: " in low)
        return ok, f"HTTP {s}; upstream sees X-Forwarded-Proto/Host/For as the ALB sends them"

    check("4b Caddy sends X-Forwarded-Proto/Host/For (echo upstream)", echo)

    def fwd_env():
        bad = []
        for svc in ("reconcile", "gateway", "eka-edge", "ops-agent"):
            cid = dc("ps", "-q", svc)[1].strip()
            r = subprocess.run(["docker", "inspect", "-f", "{{range .Config.Env}}{{println .}}{{end}}", cid],
                               capture_output=True, text=True)
            if "SERVER_FORWARD_HEADERS_STRATEGY=framework" not in r.stdout:
                bad.append(svc)
        return not bad, "SERVER_FORWARD_HEADERS_STRATEGY=framework on 4 JVM apps" if not bad else f"missing on {bad}"

    check("4c all JVM apps run SERVER_FORWARD_HEADERS_STRATEGY=framework (as services.tf)", fwd_env)

    # ---------------------------------------------------------------- 5. authenticated calls
    def gateway_call():
        body = json.dumps({"taskClass": "SUMMARY", "messages": [{"role": "USER", "content": f"Summarise break {time.time()}"}]})
        s, _, b = req("POST", url("gateway", "/api/v1/chat"),
                      headers={**bearer(st["gw"]), "Content-Type": "application/json",
                               "Idempotency-Key": f"smoke-{int(time.time())}"}, body=body)
        d = json.loads(b) if s == 200 else {}
        return s == 200 and d.get("status") in ("OK", "CACHED"), f"HTTP {s} status={d.get('status')} {repr(str(d.get('output'))[:50])}"

    check("5a gateway POST /api/v1/chat (stub provider) -> 200 OK", gateway_call)

    def get(host, path, tok):
        s, _, b = req("GET", url(host, path), headers=bearer(tok))
        return s == 200, f"HTTP {s}" + ("" if s == 200 else f" {b[:100]}")

    check("5b reconcile GET /api/v1/breaks -> 200", lambda: get("reconcile", "/api/v1/breaks", st["rec"]))
    check("5c eka edge GET /api/v1/me -> 200", lambda: get("eka", "/api/v1/me", st["eka"]))
    check("5d eka GET /api/v1/documents -> 200 (edge -> core -> db)", lambda: get("eka", "/api/v1/documents", st["eka"]))
    check("5e ops-agent GET /api/v1/runs -> 200", lambda: get("agent", "/api/v1/runs", st["ops"]))

    def unauth():
        probes = (("gateway", "POST", "/api/v1/chat"), ("reconcile", "GET", "/api/v1/breaks"),
                  ("eka", "GET", "/api/v1/me"), ("agent", "GET", "/api/v1/runs"))
        codes = [req(m, url(h, p), headers={"Content-Type": "application/json"},
                     body="{}" if m == "POST" else None)[0] for h, m, p in probes]
        return all(c == 401 for c in codes), f"codes={codes}"

    check("5f no token -> 401 on gateway, reconcile, eka, ops-agent", unauth)

    def wrong_aud():
        s, _, _ = req("GET", url("agent", "/api/v1/runs"), headers=bearer(st["gw"]))
        return s in (401, 403), f"ops-agent with an ai-gateway-audience token -> HTTP {s}"

    check("5g a token with the wrong audience is refused", wrong_aud)

    def investigation():
        if "break_id" not in st:
            return False, "no break created"
        bid = st["break_id"]
        s, _, b = req("POST", url("reconcile", f"/api/v1/breaks/{bid}/evidence"),
                      headers={**bearer(st["rec"]), "Content-Type": "multipart/form-data; boundary=XX"},
                      body=multipart_note(f"Payment 123 settled late at the custodian; ledger 100.00, bank 90.00 {time.time()}"))
        if s not in (200, 201):
            return False, f"evidence upload HTTP {s} {b[:120]}"
        ledger0 = ledger_rows()
        s, _, b = req("POST", url("reconcile", f"/api/v1/breaks/{bid}/investigations"),
                      headers={**bearer(st["rec"]), "Content-Type": "application/json"}, body="{}")
        if s != 202:
            return False, f"HTTP {s} {b[:140]}"
        job = json.loads(b)["id"]
        d = {}
        for _ in range(60):
            s, _, b = req("GET", url("reconcile", f"/api/v1/investigations/{job}"), headers=bearer(st["rec"]))
            d = json.loads(b)
            if d.get("status") not in ("PENDING", "QUEUED", "RUNNING", "IN_PROGRESS", "CLAIMED", "STARTED", None):
                break
            time.sleep(2)
        ledger1 = ledger_rows()
        reason = d.get("failureReason") or d.get("failure_reason")
        # The gateway's stub provider answers in plain text, so the job ends FAILED with MODEL_OUTPUT_NOT_VALID_JSON: the
        # expected, honest outcome of "no real model". What this proves is the path: reconcile -> token (client
        # credentials, Keycloak over Cloud-Map name) -> ai-gateway -> ledger row, plus the EKA knowledge lookup.
        path_ok = ledger1 > ledger0 and (d.get("status") != "FAILED" or reason == "MODEL_OUTPUT_NOT_VALID_JSON")
        return path_ok, (f"job status={d.get('status')} reason={reason}; gateway ledger rows for tenant-a {ledger0} -> {ledger1}"
                         f"; EKA knowledge lookup={d.get('knowledgeOutcome')}")

    def ledger_rows():
        rc, out, err = dc("exec", "-T", "postgres", "psql", "-U", "platform", "-d", "gateway", "-Atc",
                          "select count(*) from invocation_ledger where tenant_id='tenant-a'")
        return int(out.strip() or 0)

    check("5h reconcile investigation reaches ai-gateway (stub provider) and EKA with service tokens; no OpenAI", investigation)

    # ---------------------------------------------------------------- 6. claims
    def claims():
        g, e, o, r = (jwt_claims(st[k]) for k in ("gw", "eka", "ops", "rec"))

        def aud(c):
            return c["aud"] if isinstance(c["aud"], list) else [c["aud"]]

        ok = (g["iss"] == ISSUER and "ai-gateway" in aud(g) and g["tenant_id"] == "tenant-a"
              and "eka-api" in aud(e) and e["tenant_id"] == "tenant-a"
              and "ops-agent" in aud(o) and o["tenant_id"] == "tenant-a" and "OPS_RUN_VIEWER" in o.get("roles", [])
              and "reconcile-api" in aud(r) and r["tenant_id"] == "tenant-a" and "RECON_ANALYST" in r.get("roles", []))
        return ok, f"aud gw={aud(g)} eka={aud(e)} ops={aud(o)} rec={aud(r)}; tenant_id=tenant-a on all"

    check("6 tokens carry the expected iss/aud/tenant_id/roles", claims)

    # ---------------------------------------------------------------- 7. observability and public blocks
    def metrics_blocked():
        codes = [req("GET", url(h, "/actuator/prometheus"))[0] for h in ("reconcile", "eka", "gateway", "agent", "auth")]
        s_m, _, _ = req("GET", url("auth", "/metrics"))
        return all(c == 404 for c in codes + [s_m]), f"/actuator/prometheus={codes} keycloak /metrics={s_m}"

    check("7a /actuator/prometheus and /metrics blocked publicly (404) on every host", metrics_blocked)

    def kc_admin_blocked():
        codes = [req("GET", url("auth", p))[0] for p in
                 ("/admin/master/console/", "/admin/", "/realms/master/.well-known/openid-configuration")]
        return all(c == 403 for c in codes), f"codes={codes}"

    check("7b Keycloak /admin/* and /realms/master/* blocked publicly (403)", kc_admin_blocked)

    def prom_targets():
        rc, out, err = dc("exec", "-T", "prometheus", "wget", "-qO-", "http://localhost:9090/api/v1/targets")
        if rc != 0:
            return False, err[-120:]
        t = json.loads(out)["data"]["activeTargets"]
        want = {"gateway", "reconcile", "eka-edge", "keycloak", "alertmanager", "prometheus"}
        up = {x["labels"]["job"] for x in t if x["health"] == "up"}
        down = sorted({x["labels"]["job"] + ":" + (x.get("lastError") or "")[:60] for x in t if x["health"] != "up"})
        return want <= up, f"up={sorted(up)} down={down}"

    def prom_retry():
        for _ in range(12):
            ok, d = prom_targets()
            if ok:
                break
            time.sleep(5)
        return ok, d

    check("7c Prometheus scrapes gateway/reconcile/eka-edge/keycloak/alertmanager (dns_sd on <svc>.platform.internal)",
          prom_retry)

    def alert_payload(name):
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        return {"version": "4", "status": "firing", "receiver": "ops-agent", "groupLabels": {"alertname": name},
                "commonLabels": {"alertname": name}, "commonAnnotations": {}, "externalURL": "http://alertmanager:9093",
                "alerts": [{"status": "firing", "labels": {"alertname": name, "severity": "warning", "job": "gateway"},
                            "annotations": {"summary": "smoke test alert"}, "startsAt": now,
                            "fingerprint": os.urandom(8).hex()}]}

    def wait_run(name, tries=45):
        runs = []
        for _ in range(tries):
            s, _, b = req("GET", url("agent", "/api/v1/runs?limit=100"), headers=bearer(st["ops"]))
            runs = [r for r in json.loads(b)["runs"] if r["alertName"] == name]
            if runs and runs[0]["status"] not in ("QUEUED", "PENDING", "RUNNING", "CLAIMED", "ACCEPTED"):
                break
            time.sleep(2)
        return runs

    def webhook_direct():
        name = f"SmokeDirect{int(time.time())}"
        s, _, b = req("POST", url("agent", "/alerts"),
                      headers={"Authorization": f"Bearer {env['OPS_WEBHOOK_TOKEN']}", "Content-Type": "application/json"},
                      body=json.dumps(alert_payload(name)))
        if s != 202:
            return False, f"HTTP {s} {b[:120]}"
        runs = wait_run(name)
        st["direct_run"] = runs[0] if runs else None
        r = runs[0] if runs else {}
        return bool(runs), f"202; run recorded: status={r.get('status')} stop={r.get('stopReason')} steps={r.get('steps')} mailed={r.get('mailed')}"

    check("7d webhook with the bearer token -> 202; ops-agent records a run (mock model via gateway)", webhook_direct)

    def alertmanager_route():
        name = f"SmokeAM{int(time.time())}"
        now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        payload = json.dumps([{"labels": {"alertname": name, "severity": "warning", "job": "gateway"},
                               "annotations": {"summary": "smoke via alertmanager"}, "startsAt": now}])
        t1 = time.time()
        rc, out, err = dc("exec", "-T", "alertmanager", "wget", "-qO-", "--header=Content-Type: application/json",
                          f"--post-data={payload}", "http://localhost:9093/api/v2/alerts")
        if rc != 0:
            return False, f"post to alertmanager failed: {err[-100:]}"
        runs = wait_run(name, tries=70)  # group_wait is 30 s
        return bool(runs), (f"delivered by Alertmanager after ~{int(time.time() - t1)}s; run status {runs[0]['status']}"
                            if runs else "no run recorded within ~140 s")

    check("7e Alertmanager (baked config, bearer from env) -> ops-agent /alerts delivers; run recorded", alertmanager_route)

    # ---------------------------------------------------------------- 8. shared log volume
    def logs_shared():
        user = subprocess.run(["docker", "image", "inspect", "-f", "{{.Config.User}}", "cloudlike/ops-agent:local"],
                              capture_output=True, text=True).stdout.strip() or "0"
        cid = dc("ps", "-q", "ops-agent")[1].strip()
        mounts = subprocess.run(["docker", "inspect", "-f", "{{range .Mounts}}{{.Destination}} rw={{.RW}}{{println}}{{end}}", cid],
                                capture_output=True, text=True).stdout
        ro = "/shared-logs rw=false" in mounts
        vol = subprocess.run(["docker", "volume", "ls", "-q", "--filter", "label=com.docker.compose.volume=shared-logs"],
                             capture_output=True, text=True).stdout.split()[0]
        uid = user if user.replace(":", "").isdigit() else "0"
        r = subprocess.run(["docker", "run", "--rm", "--user", uid, "-v", f"{vol}:/s:ro", "busybox:1.37", "sh", "-c",
                            "ls -l /s/gateway/ && tail -c 300 /s/gateway/gateway.log"], capture_output=True, text=True)
        has = r.returncode == 0 and "gateway.log" in r.stdout and '"@timestamp"' in r.stdout
        return has and ro, f"ops-agent mount read-only={ro}; log file readable as user {user!r}; ECS JSON lines={has}"

    check("8a gateway ECS JSON log is on the shared volume, readable by ops-agent's user, mounted read-only", logs_shared)

    def logs_tool():
        run = st.get("direct_run")
        if not run:
            return False, "no run"
        s, _, b = req("GET", url("agent", f"/api/v1/runs/{run['id']}"), headers=bearer(st["ops"]))
        calls = json.loads(b).get("toolCalls", [])
        return True, f"info: tool calls recorded for the test run = {[(c['tool'], c['outcome']) for c in calls]}"

    check("8b (info) ops-agent tool calls for the test run", logs_tool)
    return finish(t0)


def finish(t0):
    ok = sum(1 for _, o, _ in RESULTS if o)
    print(f"\n{ok}/{len(RESULTS)} checks passed in {time.time() - t0:.0f}s")
    return 0 if ok == len(RESULTS) else 1
