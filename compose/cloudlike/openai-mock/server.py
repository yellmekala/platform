"""Local stand-in for the OpenAI embeddings API (POST /v1/embeddings) so reconcile-ai's evidence ingestion runs with no
paid call. Deterministic 1536-dim unit vectors derived from a hash of the text. Test-only; not part of the AWS stack."""
import hashlib
import json
import math
from http.server import BaseHTTPRequestHandler, HTTPServer

DIM = 1536


def vec(text):
    out, i = [], 0
    while len(out) < DIM:
        h = hashlib.sha256(f"{i}:{text}".encode()).digest()
        out.extend((b - 127.5) / 127.5 for b in h)
        i += 1
    out = out[:DIM]
    n = math.sqrt(sum(x * x for x in out)) or 1.0
    return [x / n for x in out]


class H(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            raw = b""
            while True:
                n = int(self.rfile.readline().strip() or b"0", 16)
                if n == 0:
                    self.rfile.readline()
                    break
                raw += self.rfile.read(n)
                self.rfile.readline()
        else:
            raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        body = json.loads(raw or b"{}")
        inp = body.get("input", [])
        inp = [inp] if isinstance(inp, str) else inp
        data = [{"object": "embedding", "index": i, "embedding": vec(str(t))} for i, t in enumerate(inp)]
        out = json.dumps({"object": "list", "data": data, "model": body.get("model", "text-embedding-3-small"),
                          "usage": {"prompt_tokens": 1, "total_tokens": 1}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"ok")

    def log_message(self, *a):
        pass


HTTPServer(("0.0.0.0", 8080), H).serve_forever()
