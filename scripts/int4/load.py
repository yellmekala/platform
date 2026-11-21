"""INT-4 concurrency driver. N parallel investigations against reconcile-ai (-> EKA edge, -> ai-gateway stub).
Stdlib only. The user token is read from a file; nothing secret is printed or written to the result.
Usage: python load.py --base URL --n 10 --token-file FILE --evidence FILE --tag LABEL [--out FILE]
Each investigation gets its own break (setup is untimed), then all N POST /investigations are released together
by a barrier. Timed: the start POST latency, and start -> terminal job status.
The analyst note carries a [[stub:reply=...]] directive, so the ai-gateway stub provider answers with a valid
proposal JSON (the stub otherwise returns plain text, which ends FAILED / MODEL_OUTPUT_NOT_VALID_JSON).
"""
import argparse, json, threading, time, uuid, urllib.request, urllib.error
from datetime import datetime

p = argparse.ArgumentParser()
p.add_argument("--base", required=True)
p.add_argument("--n", type=int, required=True)
p.add_argument("--token-file", required=True)
p.add_argument("--evidence", required=True)
p.add_argument("--tag", required=True)
p.add_argument("--out")
p.add_argument("--poll-timeout", type=int, default=240)
p.add_argument("--retry-429", action="store_true", help="on a start 429, wait Retry-After and retry once")
p.add_argument("--rerun-failed", action="store_true", help="after the run, wait 6s and start each FAILED job again once")
p.add_argument("--no-reply", action="store_true", help="plain note: the stub answers with non-JSON text")
a = p.parse_args()
H = {"Authorization": "Bearer " + open(a.token_file).read().strip()}


def call(method, path, body=None, headers=None, raw=None, timeout=60):
    h = dict(H)
    h.update(headers or {})
    data = raw
    if body is not None:
        data = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    req = urllib.request.Request(a.base + path, data=data, method=method, headers=h)
    t0 = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            txt = r.read().decode()
            return r.status, (json.loads(txt) if txt else None), dict(r.headers), time.perf_counter() - t0
    except urllib.error.HTTPError as e:
        txt = e.read().decode()
        try:
            j = json.loads(txt)
        except Exception:
            j = {"raw": txt[:200]}
        return e.code, j, dict(e.headers), time.perf_counter() - t0


def multipart(fname, content):
    b = uuid.uuid4().hex
    body = (f'--{b}\r\nContent-Disposition: form-data; name="file"; filename="{fname}"\r\n'
            f'Content-Type: text/plain\r\n\r\n').encode() + content + f"\r\n--{b}--\r\n".encode()
    return body, {"Content-Type": f"multipart/form-data; boundary={b}"}


REPLY = ('{"rootCause":"FEE_OR_CHARGE","explanation":"Stub proposal for the concurrency run.",'
         '"recommendedAction":"Confirm the fee advice.","confidence":0.9,"citedChunkIds":[]}')
NOTE = "Variance 500 USD; check bank fees."
if not a.no_reply:
    NOTE += " [[stub:reply=" + REPLY + "]]"
ev = open(a.evidence, "rb").read()
run = uuid.uuid4().hex[:8]

# ---- setup (untimed): N breaks with one evidence file each
breaks = []
for i in range(a.n):
    ref = f"BRK-INT4-{run}-{i:03d}"
    s, b, _, _ = call("POST", "/api/v1/breaks", {"breakReference": ref, "ledgerAmount": "50500.00",
                                                  "externalAmount": "50000.00", "currency": "USD"})
    assert s in (200, 201), f"break create {s} {b}"
    body, h = multipart(f"ev-{i}.txt", ev + f"\nrun {run} item {i}\n".encode())
    s2, e, _, _ = call("POST", f"/api/v1/breaks/{b['id']}/evidence", headers=h, raw=body)
    assert s2 in (200, 201, 202), f"evidence {s2} {e}"
    breaks.append(b["id"])
deadline = time.time() + 180
for bid in breaks:
    while True:
        s, evs, _, _ = call("GET", f"/api/v1/breaks/{bid}/evidence")
        if s == 200 and evs and all(x["status"] == "READY" for x in evs):
            break
        assert time.time() < deadline, f"evidence not READY: {evs}"
        time.sleep(0.5)

# ---- timed phase
barrier = threading.Barrier(a.n)
results = [None] * a.n
ts = lambda x: datetime.fromisoformat(x.replace("Z", "+00:00"))


def worker(i):
    r = {"i": i}
    barrier.wait()
    t0 = time.perf_counter()
    s, j, hdr, dt = call("POST", f"/api/v1/breaks/{breaks[i]}/investigations", {"analystNote": NOTE})
    r.update(start_status=s, start_ms=round(dt * 1000), retry_after=hdr.get("Retry-After"))
    if s == 429 and a.retry_429:
        time.sleep(float(hdr.get("Retry-After") or 1) + 0.5)
        s, j, hdr, dt = call("POST", f"/api/v1/breaks/{breaks[i]}/investigations", {"analystNote": NOTE})
        r.update(retried=True, retry_status=s)
    if s == 202:
        jid = j["id"]
        end = time.time() + a.poll_timeout
        jj = j
        while time.time() < end:
            s2, jj, _, _ = call("GET", f"/api/v1/investigations/{jid}")
            if s2 == 200 and jj["status"] in ("SUCCEEDED", "FAILED"):
                break
            time.sleep(0.25)
        r.update(job_id=jid, e2e_ms=round((time.perf_counter() - t0) * 1000), status=jj["status"],
                 failure=jj.get("failureReason"), knowledge=jj.get("knowledgeOutcome"),
                 knowledge_reason=jj.get("knowledgeReason"), proposal_id=jj.get("proposalId"))
        if jj.get("startedAt") and jj.get("createdAt"):
            r["queue_ms"] = round((ts(jj["startedAt"]) - ts(jj["createdAt"])).total_seconds() * 1000)
            if jj.get("finishedAt"):
                r["run_ms"] = round((ts(jj["finishedAt"]) - ts(jj["startedAt"])).total_seconds() * 1000)
    results[i] = r


th = [threading.Thread(target=worker, args=(i,)) for i in range(a.n)]
w0 = time.perf_counter()
[t.start() for t in th]
[t.join() for t in th]
wall = time.perf_counter() - w0

# ---- optional: re-run FAILED_RETRYABLE jobs once (EKA bucket refilled by then)
if a.rerun_failed:
    time.sleep(6)
    for r in results:
        if r.get("status") == "FAILED":
            s, j, _, _ = call("POST", f"/api/v1/breaks/{breaks[r['i']]}/investigations", {"analystNote": NOTE})
            r["rerun_start"] = s
            if s == 202:
                end = time.time() + a.poll_timeout
                while time.time() < end:
                    s2, jj, _, _ = call("GET", f"/api/v1/investigations/{j['id']}")
                    if s2 == 200 and jj["status"] in ("SUCCEEDED", "FAILED"):
                        break
                    time.sleep(0.25)
                r.update(rerun_status=jj["status"], rerun_knowledge=jj.get("knowledgeOutcome"),
                         rerun_failure=jj.get("failureReason"), proposal_id=jj.get("proposalId"))

# ---- post checks: route and break status (never RESOLVED, never auto-resolved)
for r in results:
    if r.get("proposal_id"):
        s, pr, _, _ = call("GET", f"/api/v1/proposals/{r['proposal_id']}")
        r["route"] = pr.get("route") if s == 200 else f"HTTP {s}"
    s, b, _, _ = call("GET", f"/api/v1/breaks/{breaks[r['i']]}")
    r["break_status"] = b.get("status") if s == 200 else f"HTTP {s}"


def pct(xs, q):
    xs = sorted(xs)
    if not xs:
        return None
    k = (len(xs) - 1) * q
    f = int(k)
    c = min(f + 1, len(xs) - 1)
    return round(xs[f] + (xs[c] - xs[f]) * (k - f))


def count(key):
    d = {}
    for r in results:
        d[str(r.get(key))] = d.get(str(r.get(key)), 0) + 1
    return d


e2e = [r["e2e_ms"] for r in results if "e2e_ms" in r]
st = [r["start_ms"] for r in results]
summary = {
    "tag": a.tag, "n": a.n, "wall_ms": round(wall * 1000),
    "start_http": count("start_status"), "retry_status": count("retry_status"), "job_status": count("status"), "failure": count("failure"),
    "knowledge": count("knowledge"), "knowledge_reason": count("knowledge_reason"), "route": count("route"),
    "break_status": count("break_status"), "rerun_start": count("rerun_start"), "rerun_status": count("rerun_status"),
    "start_ms": {"p50": pct(st, .5), "p95": pct(st, .95), "max": max(st)},
    "e2e_ms": {"p50": pct(e2e, .5), "p95": pct(e2e, .95), "p99": pct(e2e, .99), "max": max(e2e) if e2e else None},
    "queue_ms_p95": pct([r["queue_ms"] for r in results if r.get("queue_ms") is not None], .95),
    "run_ms_p50": pct([r["run_ms"] for r in results if r.get("run_ms") is not None], .5),
    "retry_after_seen": sorted({str(r["retry_after"]) for r in results if r.get("retry_after")}),
}
s, v, _, _ = call("GET", "/api/v1/audit/verify")
summary["audit_verify"] = v if s == 200 else f"HTTP {s}"
print(json.dumps(summary, indent=1))
if a.out:
    json.dump({"summary": summary, "items": results}, open(a.out, "w"), indent=1)
