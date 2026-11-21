"""INT-4b: two reconcile-ai replicas on one Postgres. Stdlib only; tokens read from files, never printed.
Usage: python replicas.py --a http://localhost:8785 --b http://localhost:8786 --token-file A --sre-token-file S
         --tenant-b-token-file B --evidence FILE --out FILE --phase limiter|race
 limiter: tenant-a, K breaks per replica, all starts released together, K > burst (20): shows whether the start limiter is per instance.
 race:    tenant-b, K breaks, every break started on BOTH replicas at the same moment: exactly one job per break expected.
After either phase the script waits for the jobs and prints per-replica status counts; the caller checks the database
(duplicate jobs, duplicate llm_call, owner_node split) and the audit chain with SRE_ADMIN.
"""
import argparse, json, threading, time, urllib.error, urllib.request, uuid

ap = argparse.ArgumentParser()
ap.add_argument("--a", required=True)
ap.add_argument("--b", required=True)
ap.add_argument("--token-file", required=True)
ap.add_argument("--sre-token-file")
ap.add_argument("--evidence", required=True)
ap.add_argument("--phase", choices=["limiter", "race"], required=True)
ap.add_argument("--k", type=int, default=30)
ap.add_argument("--out")
a = ap.parse_args()
TOK = open(a.token_file).read().strip()
REPLY = ('{"rootCause":"FEE_OR_CHARGE","explanation":"Stub proposal for the concurrency run.",'
         '"recommendedAction":"Confirm the fee advice.","confidence":0.9,"citedChunkIds":[]}')
NOTE = "Variance 500 USD; check bank fees. [[stub:reply=" + REPLY + "]]"
ev = open(a.evidence, "rb").read()


def call(base, method, path, body=None, raw=None, headers=None, tok=TOK):
    h = {"Authorization": "Bearer " + tok}
    h.update(headers or {})
    data = raw
    if body is not None:
        data = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    req = urllib.request.Request(base + path, data=data, method=method, headers=h)
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            txt = r.read().decode()
            return r.status, (json.loads(txt) if txt else None), time.perf_counter() - t0
    except urllib.error.HTTPError as e:
        txt = e.read().decode()
        try:
            return e.code, json.loads(txt), time.perf_counter() - t0
        except Exception:
            return e.code, {"raw": txt[:120]}, time.perf_counter() - t0


def mk_break(base, n):
    run = uuid.uuid4().hex[:8]
    ids = []
    for i in range(n):
        s, b, _ = call(base, "POST", "/api/v1/breaks", {"breakReference": f"BRK-R-{run}-{i:03d}", "ledgerAmount": "50500.00",
                                                        "externalAmount": "50000.00", "currency": "USD"})
        assert s in (200, 201), (s, b)
        bd = uuid.uuid4().hex
        body = (f'--{bd}\r\nContent-Disposition: form-data; name="file"; filename="e{i}.txt"\r\nContent-Type: text/plain\r\n\r\n').encode() \
            + ev + f"\nrun {run} item {i}\n".encode() + f"\r\n--{bd}--\r\n".encode()
        s2, e, _ = call(base, "POST", f"/api/v1/breaks/{b['id']}/evidence", raw=body,
                        headers={"Content-Type": f"multipart/form-data; boundary={bd}"})
        assert s2 in (200, 201, 202), (s2, e)
        ids.append(b["id"])
    for bid in ids:
        for _ in range(200):
            s, evs, _ = call(a.a, "GET", f"/api/v1/breaks/{bid}/evidence")
            if s == 200 and evs and all(x["status"] == "READY" for x in evs):
                break
            time.sleep(0.5)
    return ids


def start(base, bid, out, key):
    s, j, dt = call(base, "POST", f"/api/v1/breaks/{bid}/investigations", {"analystNote": NOTE})
    out[key] = {"status": s, "job": (j or {}).get("id") if s == 202 else None, "ms": round(dt * 1000),
                "problem": None if s == 202 else (j or {}).get("code") or (j or {}).get("title") or (j or {}).get("detail")}


def wait_jobs(items):
    end = time.time() + 240
    final = {}
    for k, v in items.items():
        if not v["job"]:
            continue
        base = a.a if k[0] == "a" else a.b
        while time.time() < end:
            s, j, _ = call(base, "GET", f"/api/v1/investigations/{v['job']}")
            if s == 200 and j["status"] in ("SUCCEEDED", "FAILED"):
                final[k] = (j["status"], j.get("failureReason"))
                break
            time.sleep(0.3)
    return final


res = {"phase": a.phase}
out = {}
if a.phase == "limiter":
    ba, bb = mk_break(a.a, a.k), mk_break(a.b, a.k)
    bar = threading.Barrier(2 * a.k)
    th = []
    for i in range(a.k):
        for side, base, ids in (("a", a.a, ba), ("b", a.b, bb)):
            def w(side=side, base=base, bid=ids[i], i=i):
                bar.wait()
                start(base, bid, out, (side, i))
            th.append(threading.Thread(target=w))
else:
    bids = mk_break(a.a, a.k)
    bar = threading.Barrier(2 * a.k)
    th = []
    for i in range(a.k):
        for side, base in (("a", a.a), ("b", a.b)):
            def w(side=side, base=base, bid=bids[i], i=i):
                bar.wait()
                start(base, bid, out, (side, i))
            th.append(threading.Thread(target=w))
    res["breaks"] = bids
[t.start() for t in th]
[t.join() for t in th]
summary = {}
for side in ("a", "b"):
    c = {}
    for (s, _), v in out.items():
        if s == side:
            key = str(v["status"]) + (":" + str(v["problem"]) if v["problem"] else "")
            c[key] = c.get(key, 0) + 1
    summary["replica_" + side + "_start"] = c
final = wait_jobs(out)
fc = {}
for k, v in final.items():
    fc[f"{k[0]}:{v[0]}:{v[1]}"] = fc.get(f"{k[0]}:{v[0]}:{v[1]}", 0) + 1
summary["final"] = fc
res["summary"] = summary
res["jobs"] = sorted(v["job"] for v in out.values() if v["job"])
print(json.dumps(summary, indent=1))
if a.sre_token_file:
    for side, base in (("a", a.a), ("b", a.b)):
        s, v, _ = call(base, "GET", "/api/v1/audit/verify", tok=open(a.sre_token_file).read().strip())
        print("audit verify via replica", side, s, v)
if a.out:
    json.dump(res, open(a.out, "w"), indent=1)
