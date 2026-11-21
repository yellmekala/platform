"""INT-4b: per-tenant rate-limit isolation. Tenant A floods one endpoint while tenant B makes a few calls at the same
moment, both with their own service identity (client credentials), against the EKA edge search and the ai-gateway chat.
Prints status-code counts per tenant, Retry-After values and latency. Tokens stay in memory. Stdlib only.
Usage: python tenant_burst.py --a 60 --b 15   (env: INT4_KC_PORT, INT4_EKA_PORT, INT4_GW_PORT, KC_SVC_TENANT_A/B_SECRET)
"""
import argparse, json, os, threading, time, urllib.error, urllib.parse, urllib.request, uuid

ap = argparse.ArgumentParser()
ap.add_argument("--a", type=int, default=60)
ap.add_argument("--b", type=int, default=15)
ap.add_argument("--out")
a = ap.parse_args()
KC = "http://localhost:%s/realms/platform/protocol/openid-connect/token" % os.environ.get("INT4_KC_PORT", "8590")
EKA = "http://localhost:%s/api/v1/search" % os.environ.get("INT4_EKA_PORT", "8680")
GW = "http://localhost:%s/api/v1/chat" % os.environ.get("INT4_GW_PORT", "8580")


def token(tenant, scope):
    d = urllib.parse.urlencode({"grant_type": "client_credentials", "client_id": "svc-reconcile-tenant-" + tenant,
                                "client_secret": os.environ["KC_SVC_TENANT_%s_SECRET" % tenant.upper()], "scope": scope}).encode()
    return json.load(urllib.request.urlopen(urllib.request.Request(KC, data=d)))["access_token"]


def run(label, url, scope, mk):
    toks = {"a": token("a", scope), "b": token("b", scope)}
    jobs = [("a", i) for i in range(a.a)] + [("b", i) for i in range(a.b)]
    out = {}
    bar = threading.Barrier(len(jobs))

    def w(t, i):
        data, hdr = mk()
        hdr.update({"Authorization": "Bearer " + toks[t], "Content-Type": "application/json"})
        bar.wait()
        t0 = time.perf_counter()
        try:
            r = urllib.request.urlopen(urllib.request.Request(url, data=data, headers=hdr), timeout=60)
            code, h, body = r.status, dict(r.headers), r.read()
        except urllib.error.HTTPError as e:
            code, h, body = e.code, dict(e.headers), e.read()
        err = ""
        if code == 429:
            try:
                err = json.loads(body).get("code") or json.loads(body).get("type", "")
            except Exception:
                pass
        out[(t, i)] = (code, round((time.perf_counter() - t0) * 1000), h.get("Retry-After"), err)

    th = [threading.Thread(target=w, args=j) for j in jobs]
    [t.start() for t in th]
    [t.join() for t in th]
    res = {}
    for t in ("a", "b"):
        rows = [v for (tt, _), v in out.items() if tt == t]
        codes = {}
        for c, _, _, _ in rows:
            codes[c] = codes.get(c, 0) + 1
        lat = sorted(r[1] for r in rows)
        if not lat:
            continue
        res[t] = {"n": len(rows), "codes": codes, "p50_ms": lat[len(lat) // 2], "max_ms": lat[-1],
                  "retry_after": sorted({r[2] for r in rows if r[2]}), "429_kind": sorted({r[3] for r in rows if r[3]})}
        print(label, "tenant-" + t, res[t])
    return res


results = {}
results["eka_search"] = run("EKA /search", EKA, "aud-eka-api",
                            lambda: (json.dumps({"query": "bank fee procedure", "top_k": 3}).encode(), {}))
time.sleep(12)   # let both buckets refill
results["gateway_chat"] = run("gateway /chat", GW, "aud-ai-gateway",
                              lambda: (json.dumps({"taskClass": "SUMMARY", "messages": [{"role": "USER", "content": "hello"}]}).encode(),
                                       {"Idempotency-Key": "int4b-" + uuid.uuid4().hex}))
if a.out:
    json.dump(results, open(a.out, "w"), indent=1)
