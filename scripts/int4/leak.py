"""INT-4 / INT-4b leak scan. Fails (exit 1) on any hit.

Usage (run in the directory that holds app-*.log and clog-*.txt):
  python leak.py [--canary STR] [--fake-secret STR] [--token-file FILE ...]
                 [--db LABEL=DOCKER_CONTAINER:DB:USER ...] [--db-allow LABEL:TABLE ...] [--min-lines N]

1. Log files: app-*.log (reconcile-ai) and clog-*.txt (container logs from collect_logs.sh, FULL logs with line counts).
   Patterns: JWT shape, Bearer value, analyst note text, stub reply text, evidence text, stub directive marker,
   plus the planted canary, the fake secret, every given bearer token (whole, payload part, signature part), and the
   exact values of the platform client and admin secrets from the environment (compared in memory, never printed).
2. Databases: every column of every table (row cast to text) in each --db is searched for the same planted markers and
   secrets. LABEL=container:db:user is run through `docker exec -i <container> psql`. Markers go to psql on stdin, never on a
   command line, and are never printed. A table named in --db-allow LABEL:TABLE may hold the canary and the fake
   secret (the evidence store: it is the customer's own data in its own database); it is still scanned for bearer
   tokens and client secrets. The canary must show up in the allowed table (positive control, proves the scan works).
Only counts and table names are printed.
"""
import argparse, glob, os, re, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument("--canary")
ap.add_argument("--fake-secret")
ap.add_argument("--token-file", action="append", default=[])
ap.add_argument("--db", action="append", default=[])
ap.add_argument("--db-allow", action="append", default=[])
ap.add_argument("--min-lines", type=int, default=0, help="fail if a clog file has fewer lines (truncation guard)")
a = ap.parse_args()

secrets = {k: os.environ[k] for k in ("KC_SVC_TENANT_A_SECRET", "KC_SVC_TENANT_B_SECRET", "KC_ADMIN_PASSWORD",
                                      "KC_OPS_AGENT_GATEWAY_SECRET", "OPENAI_API_KEY") if os.environ.get(k)}
markers = {}   # name -> value; planted values that must not reach logs, the ledger, llm_call or audit rows
if a.canary:
    markers["canary"] = a.canary
if a.fake_secret:
    markers["fake secret"] = a.fake_secret
for i, tf in enumerate(a.token_file):
    tok = open(tf).read().strip()
    parts = tok.split(".")
    markers[f"bearer token {i} (whole)"] = tok
    if len(parts) == 3:
        markers[f"bearer token {i} (payload)"] = parts[1]
        markers[f"bearer token {i} (signature)"] = parts[2]

patterns = {"JWT (eyJ...)": re.compile(r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"),
            "Bearer value": re.compile(r"Bearer\s+[A-Za-z0-9._-]{20,}"),
            "analyst note text": re.compile(r"check bank fees", re.I),
            "stub reply text": re.compile(r"Stub proposal for the concurrency run|FEE_OR_CHARGE"),
            "evidence text": re.compile(r"counterparty|BRK-3001", re.I), "break amount": re.compile(r"50500|50,500"),
            "prompt marker": re.compile(r"\[\[stub:")}
failed = False

# ---- 1. logs
for f in sorted(glob.glob("app-*.log") + glob.glob("clog-*.txt")):
    t = open(f, encoding="utf-8", errors="replace").read()
    n = len(t.splitlines())
    hits = {k: len(p.findall(t)) for k, p in patterns.items()}
    hits.update({k: t.count(v) for k, v in markers.items()})
    sec = {k: t.count(v) for k, v in secrets.items()}
    bad = {k: v for k, v in hits.items() if v}
    sec_bad = {k: v for k, v in sec.items() if v}
    print(f, n, "lines;", bad or "no pattern hits", "| secret value hits:", sec_bad or "0")
    if bad or sec_bad or (f.startswith("clog-") and n < a.min_lines):
        failed = True

# ---- 2. databases
SQL = """
DO $$
DECLARE r record; c bigint; m record;
BEGIN
  CREATE TEMP TABLE _m(name text, val text);
  CREATE TEMP TABLE _hits(tbl text, name text, n bigint);
  %s
  FOR r IN SELECT table_schema s, table_name t FROM information_schema.tables
           WHERE table_type = 'BASE TABLE' AND table_schema NOT IN ('pg_catalog', 'information_schema') LOOP
    FOR m IN SELECT name, val FROM _m LOOP
      -- text columns match directly; bytea columns are shown as hex, so the hex form of the marker is searched too
      EXECUTE format('SELECT count(*) FROM %%I.%%I x WHERE position($1 in x::text) > 0 OR position($2 in x::text) > 0', r.s, r.t)
        INTO c USING m.val, encode(convert_to(m.val, 'UTF8'), 'hex');
      IF c > 0 THEN INSERT INTO _hits VALUES (r.s || '.' || r.t, m.name, c); END IF;
    END LOOP;
    -- any JWT-shaped value (a bearer token of any run, including ones no longer on disk)
    EXECUTE format('SELECT count(*) FROM %%I.%%I x WHERE x::text ~ $1', r.s, r.t) INTO c
      USING 'eyJ[A-Za-z0-9_-]{10,}[.][A-Za-z0-9_-]{10,}';
    IF c > 0 THEN INSERT INTO _hits VALUES (r.s || '.' || r.t, 'JWT shape', c); END IF;
  END LOOP;
END $$;
"""


def lit(v):
    return "'" + v.replace("'", "''") + "'"


for spec in a.db:
    label, target = spec.split("=", 1)
    container, db, user = target.split(":")
    vals = {**markers, **{f"secret {k}": v for k, v in secrets.items()}}
    ins = "\n".join(f"INSERT INTO _m VALUES ({lit(k)}, {lit(v)});" for k, v in vals.items())
    # one session: the DO block creates temp tables that vanish with it, so the hits are RAISEd as NOTICE lines
    sql = SQL % ins
    sql = sql.replace("END $$;", "  FOR m IN SELECT tbl, name, n FROM _hits LOOP RAISE NOTICE 'HIT % | % | %', m.tbl, m.name, m.n; END LOOP;\nEND $$;")
    p = subprocess.run(["docker", "exec", "-i", container, "psql", "-q", "-v", "ON_ERROR_STOP=1", "-U", user, "-d", db],
                       input=sql, capture_output=True, text=True)
    if p.returncode != 0:
        print(label, "DB SCAN ERROR", p.stderr.strip()[:300].replace("\n", " "))
        failed = True
        continue
    hits = []
    for line in p.stderr.splitlines():
        mm = re.search(r"HIT (\S+) \| (.+) \| (\d+)$", line)
        if mm:
            hits.append((mm.group(1), mm.group(2), int(mm.group(3))))
    allowed = {x.split(":", 1)[1] for x in a.db_allow if x.split(":", 1)[0] == label}
    unexpected = [h for h in hits if not (h[0].split(".")[-1] in allowed and h[1] in ("canary", "fake secret"))]
    expected = [h for h in hits if h not in unexpected]
    tables = subprocess.run(["docker", "exec", "-i", container, "psql", "-q", "-tA", "-U", user, "-d", db, "-c",
                             "SELECT count(*) FROM information_schema.tables WHERE table_type='BASE TABLE' AND table_schema NOT IN ('pg_catalog','information_schema')"],
                            capture_output=True, text=True).stdout.strip()
    print(f"DB {label}: {tables} tables scanned for {len(vals)} markers/secrets;",
          "allowed (evidence store) hits:", expected or "none", "; UNEXPECTED hits:", unexpected or "none")
    if unexpected:
        failed = True
    if allowed and not any(h[1] == "canary" for h in expected) and "canary" in markers:
        print(f"DB {label}: positive control missing (canary not found in {sorted(allowed)}); scan unproven")
        failed = True

print("RESULT:", "FAIL" if failed else "PASS (no hits)")
sys.exit(1 if failed else 0)
