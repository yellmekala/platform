#!/usr/bin/env python3
"""Smoke checks for compose/cloudlike (stdlib only). Run through smoke.sh. --wait-only: exit 0 when the stack answers."""
import base64
import http.client
import json
import os
import socket
import ssl
import subprocess
import sys
import time
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
DOMAIN = "attestlab.localhost"
HOSTS = {n: f"{n}.{DOMAIN}" for n in ("reconcile", "eka", "gateway", "auth", "agent")}
ISSUER = f"https://{HOSTS['auth']}/realms/platform"

# *.localhost is not resolved to loopback by every OS resolver: pin it, like curl --resolve.
_orig_getaddrinfo = socket.getaddrinfo


def _getaddrinfo(host, *a, **k):
    if isinstance(host, str) and (host == DOMAIN or host.endswith("." + DOMAIN)):
        host = "127.0.0.1"
    return _orig_getaddrinfo(host, *a, **k)


socket.getaddrinfo = _getaddrinfo

CTX = ssl.create_default_context(cafile=os.path.join(HERE, "ca", "root.crt"))


class Jar:
    def __init__(self):
        self.c = {}

    def update(self, headers):
        for k, v in headers:
            if k.lower() == "set-cookie":
                nv = v.split(";", 1)[0]
                n, _, val = nv.partition("=")
                self.c[n] = val

    def header(self):
        return "; ".join(f"{k}={v}" for k, v in self.c.items())


def req(method, url, headers=None, body=None, jar=None, timeout=30):
    u = urllib.parse.urlsplit(url)
    conn = http.client.HTTPSConnection(u.hostname, u.port or 443, context=CTX, timeout=timeout)
    h = dict(headers or {})
    if jar and jar.c:
        h["Cookie"] = jar.header()
    if isinstance(body, dict):
        body = urllib.parse.urlencode(body)
        h.setdefault("Content-Type", "application/x-www-form-urlencoded")
    elif isinstance(body, (list,)):
        body = json.dumps(body)
    path = u.path or "/"
    if u.query:
        path += "?" + u.query
    conn.request(method, path, body=body, headers=h)
    r = conn.getresponse()
    data = r.read()
    if jar:
        jar.update(r.getheaders())
    hdrs = {k.lower(): v for k, v in r.getheaders()}
    conn.close()
    return r.status, hdrs, data.decode("utf-8", "replace")


def jwt_claims(tok):
    p = tok.split(".")[1]
    return json.loads(base64.urlsafe_b64decode(p + "=" * (-len(p) % 4)))


def dc(*args, inp=None):
    r = subprocess.run(["docker", "compose", *args], cwd=HERE, capture_output=True, text=True, input=inp)
    return r.returncode, r.stdout, r.stderr


def load_env():
    env = {}
    for line in open(os.path.join(HERE, ".env")):
        if "=" in line and not line.startswith("#"):
            k, _, v = line.strip().partition("=")
            env[k] = v
    return env


def wait_only():
    checks = [
        (HOSTS["auth"], "/realms/platform/.well-known/openid-configuration"),
        (HOSTS["reconcile"], "/actuator/health/liveness"),
        (HOSTS["eka"], "/api/v1/auth/config"),
        (HOSTS["gateway"], "/console-config.js"),
        (HOSTS["agent"], "/actuator/health/liveness"),
    ]
    for host, path in checks:
        try:
            s, _, _ = req("GET", f"https://{host}{path}", timeout=5)
        except Exception:
            return 1
        if s != 200:
            return 1
    return 0


if __name__ == "__main__":
    if "--wait-only" in sys.argv:
        sys.exit(wait_only())
    import checks
    sys.exit(checks.run())
