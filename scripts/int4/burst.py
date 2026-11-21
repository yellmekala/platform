import json, os, sys, threading, time, urllib.request, urllib.error, uuid
kc = "http://localhost:%s/realms/platform/protocol/openid-connect/token" % os.environ.get("INT4_KC_PORT", "8590")
def token(scope):
    import urllib.parse
    d = urllib.parse.urlencode({"grant_type": "client_credentials", "client_id": "svc-reconcile-tenant-a",
                                "client_secret": os.environ["KC_SVC_TENANT_A_SECRET"], "scope": scope}).encode()
    return json.load(urllib.request.urlopen(urllib.request.Request(kc, data=d)))["access_token"]
def burst(label, url, tok, mk, n):
    out = [None] * n; bar = threading.Barrier(n)
    def w(i):
        data, hdr = mk(i); hdr["Authorization"] = "Bearer " + tok; hdr["Content-Type"] = "application/json"
        bar.wait(); t0 = time.perf_counter()
        try:
            r = urllib.request.urlopen(urllib.request.Request(url, data=data, headers=hdr), timeout=60); code, body, h = r.status, r.read(), dict(r.headers)
        except urllib.error.HTTPError as e: code, body, h = e.code, e.read(), dict(e.headers)
        out[i] = (code, round((time.perf_counter() - t0) * 1000), h.get("Retry-After"), body[:160])
    th = [threading.Thread(target=w, args=(i,)) for i in range(n)]; [t.start() for t in th]; [t.join() for t in th]
    codes = {}
    for c, _, _, _ in out: codes[c] = codes.get(c, 0) + 1
    lat = sorted(x[1] for x in out)
    ra = sorted({x[2] for x in out if x[2]})
    sample = next((x[3].decode(errors="replace") for x in out if x[0] == 429), "")
    print(label, "n=%d" % n, "codes=%s" % codes, "p50=%d p95=%d max=%d ms" % (lat[n // 2], lat[int(n * .95)], lat[-1]), "retry-after=%s" % ra, "429 body=%s" % sample)
n = int(sys.argv[1])
burst("EKA /search direct", "http://localhost:%s/api/v1/search" % os.environ.get("INT4_EKA_PORT", "8680"), token("aud-eka-api"),
      lambda i: (json.dumps({"query": "bank fee procedure", "top_k": 3}).encode(), {}), n)
burst("gateway /chat direct", "http://localhost:%s/api/v1/chat" % os.environ.get("INT4_GW_PORT", "8580"), token("aud-ai-gateway"),
      lambda i: (json.dumps({"taskClass": "SUMMARY", "messages": [{"role": "USER", "content": "hello"}]}).encode(), {"Idempotency-Key": "int4-" + uuid.uuid4().hex}), n)
