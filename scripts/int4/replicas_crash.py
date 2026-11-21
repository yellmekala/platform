"""INT-4b: replica A is killed while it holds running and queued jobs; replica B's recovery sweep must settle them.
Usage: python replicas_crash.py --a URL --b URL --token-file F --evidence F --kill-port 8785 [--k 12] [--out F]
Lease and sweep must be short on both replicas (RECONCILE_INVESTIGATION_LEASESECONDS=20, ..._SWEEPINTERVALMS=5000).
Prints the job states seen on replica B after the kill. The caller then inspects the database for duplicate llm_call rows.
"""
import argparse, json, subprocess, time, urllib.request, urllib.error, uuid
ap = argparse.ArgumentParser()
for n in ("--a", "--b", "--token-file", "--evidence", "--kill-port"):
    ap.add_argument(n, required=True)
ap.add_argument("--k", type=int, default=12)
ap.add_argument("--out")
a = ap.parse_args()
TOK = open(a.token_file).read().strip()
REPLY = ('{"rootCause":"FEE_OR_CHARGE","explanation":"Stub proposal for the concurrency run.",'
         '"recommendedAction":"Confirm the fee advice.","confidence":0.9,"citedChunkIds":[]}')
NOTE = "Variance 500 USD; check bank fees. [[stub:reply=" + REPLY + "]]"
ev = open(a.evidence, "rb").read()


def call(base, method, path, body=None, raw=None, headers=None):
    h = {"Authorization": "Bearer " + TOK}
    h.update(headers or {})
    data = raw
    if body is not None:
        data = json.dumps(body).encode(); h["Content-Type"] = "application/json"
    try:
        with urllib.request.urlopen(urllib.request.Request(base + path, data=data, method=method, headers=h), timeout=30) as r:
            t = r.read().decode(); return r.status, json.loads(t) if t else None
    except urllib.error.HTTPError as e:
        return e.code, {}


run = uuid.uuid4().hex[:8]; ids = []
for i in range(a.k):
    s, b = call(a.a, "POST", "/api/v1/breaks", {"breakReference": f"BRK-C-{run}-{i:03d}", "ledgerAmount": "50500.00", "externalAmount": "50000.00", "currency": "USD"})
    bd = uuid.uuid4().hex
    body = (f'--{bd}\r\nContent-Disposition: form-data; name="file"; filename="e{i}.txt"\r\nContent-Type: text/plain\r\n\r\n').encode() + ev + f"\nrun {run} {i}\n".encode() + f"\r\n--{bd}--\r\n".encode()
    call(a.a, "POST", f"/api/v1/breaks/{b['id']}/evidence", raw=body, headers={"Content-Type": f"multipart/form-data; boundary={bd}"})
    ids.append(b["id"])
for bid in ids:
    for _ in range(200):
        s, evs = call(a.a, "GET", f"/api/v1/breaks/{bid}/evidence")
        if s == 200 and evs and all(x["status"] == "READY" for x in evs): break
        time.sleep(0.5)
jobs = []
for bid in ids:
    s, j = call(a.a, "POST", f"/api/v1/breaks/{bid}/investigations", {"analystNote": NOTE})
    if s == 202: jobs.append(j["id"])
time.sleep(float(__import__("os").environ.get("KILL_DELAY", "1.5")))
out = subprocess.run("netstat -ano", capture_output=True, text=True, shell=True).stdout
pid = next((l.split()[-1] for l in out.splitlines() if f":{a.kill_port} " in l and "LISTEN" in l and l.split()[1].endswith(":" + a.kill_port)), None)
subprocess.run(["taskkill", "/F", "/PID", pid], capture_output=True)
print("started", len(jobs), "jobs on A, killed A (port", a.kill_port, ")")
t0 = time.time(); seen = {}
while time.time() - t0 < 120:
    states = {}
    for jid in jobs:
        s, j = call(a.b, "GET", f"/api/v1/investigations/{jid}")
        states[jid] = (j.get("status"), j.get("failureReason")) if s == 200 else (f"HTTP {s}", None)
    seen = states
    if all(v[0] in ("SUCCEEDED", "FAILED") for v in states.values()): break
    time.sleep(3)
summary = {}
for v in seen.values(): summary[f"{v[0]}:{v[1]}"] = summary.get(f"{v[0]}:{v[1]}", 0) + 1
print("after", round(time.time() - t0), "s, states seen via replica B:", summary)
if a.out: json.dump({"jobs": jobs, "states": summary}, open(a.out, "w"), indent=1)
