"""Scripted browser-less OIDC authorization-code + PKCE (S256) login for the public client gateway-console (GW-1).

Does what gateway-console/src/oidc.ts does: discovery, authorize redirect with code_challenge, the login form post
Keycloak shows a browser, the redirect back with ?code=&state=, and the token call with the code_verifier and no
client secret. Password comes from the environment (PKCE_PASSWORD), never argv. Prints the access token on success
(captured by the caller, never logged) or `ERR <what>` on a refusal.

usage: pkce_login.py <issuer> <username> [--mode ok|no-pkce|bad-verifier|bad-redirect|replay|plain]
"""
import base64, hashlib, html, json, os, re, secrets, sys, urllib.error, urllib.parse, urllib.request

CLIENT = "gateway-console"
REDIRECT = "http://localhost:5173/"


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def main():
    issuer, user = sys.argv[1], sys.argv[2]
    mode = sys.argv[sys.argv.index("--mode") + 1] if "--mode" in sys.argv else "ok"
    op = urllib.request.build_opener(NoRedirect)
    jar = {}  # cookies by hand: http.cookiejar drops the host-only cookies of plain `localhost`

    def call(req):
        if jar:
            req.add_header("Cookie", "; ".join("%s=%s" % kv for kv in jar.items()))
        try:
            r = op.open(req, timeout=20)
        except urllib.error.HTTPError as e:
            r = e
        for c in r.headers.get_all("Set-Cookie") or []:
            k, _, v = c.split(";")[0].partition("=")
            jar[k] = v
        return r.status if hasattr(r, "status") else r.code, dict(r.headers), r.read().decode()

    disc = json.load(urllib.request.urlopen(issuer + "/.well-known/openid-configuration"))
    verifier = b64u(secrets.token_bytes(32))
    state = b64u(secrets.token_bytes(16))
    q = {"response_type": "code", "client_id": CLIENT, "redirect_uri": REDIRECT, "scope": "openid", "state": state}
    if mode == "bad-redirect":
        q["redirect_uri"] = "http://evil.invalid/cb"
    if mode != "no-pkce":
        q["code_challenge"] = b64u(hashlib.sha256(verifier.encode()).digest()) if mode != "plain" else verifier
        q["code_challenge_method"] = "S256" if mode != "plain" else "plain"
    st, hd, body = call(urllib.request.Request(disc["authorization_endpoint"] + "?" + urllib.parse.urlencode(q)))
    loc = hd.get("Location", "")
    if st in (301, 302, 303) and loc.startswith(REDIRECT):  # Keycloak redirected the error back to the client
        print("ERR authorize-redirect-error " + urllib.parse.parse_qs(urllib.parse.urlparse(loc).query).get("error", ["?"])[0]); return
    m = re.search(r'<form[^>]*id="kc-form-login"[^>]*action="([^"]+)"', body) or re.search(r'action="([^"]+login-actions/authenticate[^"]*)"', body)
    if st != 200 or not m:
        print("ERR authorize-%s" % st); return
    action = html.unescape(m.group(1))
    form = urllib.parse.urlencode({"username": user, "password": os.environ["PKCE_PASSWORD"], "credentialId": ""}).encode()
    st, hd, body = call(urllib.request.Request(action, data=form))
    if os.environ.get("PKCE_DEBUG"):
        sys.stderr.write(re.sub(r"s+"," ",re.sub(r"<[^>]+>"," ",body))[-600:] + chr(10))
    loc = hd.get("Location", "")
    if st != 302 or not loc.startswith(REDIRECT):
        print("ERR login-%s" % st); return
    qs = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)
    if qs.get("state", [""])[0] != state or "code" not in qs:
        print("ERR state-or-code"); return
    code = qs["code"][0]

    def exchange(v):
        data = urllib.parse.urlencode({"grant_type": "authorization_code", "client_id": CLIENT, "code": code,
                                       "redirect_uri": REDIRECT, "code_verifier": v}).encode()
        return call(urllib.request.Request(disc["token_endpoint"], data=data))

    if mode == "bad-verifier":
        st, _, body = exchange(b64u(secrets.token_bytes(32)))
        print("ERR token-%s %s" % (st, json.loads(body).get("error")) if st != 200 else "UNEXPECTED-TOKEN"); return
    st, _, body = exchange(verifier)
    if st != 200:
        print("ERR token-%s %s" % (st, json.loads(body).get("error"))); return
    if mode == "replay":
        st2, _, b2 = exchange(verifier)
        print("ERR replay-%s %s" % (st2, json.loads(b2).get("error")) if st2 != 200 else "UNEXPECTED-TOKEN"); return
    print(json.loads(body)["access_token"])


main()
