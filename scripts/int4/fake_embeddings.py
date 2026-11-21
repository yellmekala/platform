"""INT-4: a local stand-in for the OpenAI embeddings endpoint, so reconcile-ai can ingest evidence with no paid call.
Deterministic 1536-dim unit vectors derived from the input text (sha256 seeded). Listens on 127.0.0.1 only.
Usage: python fake_embeddings.py <port>
"""
import hashlib, json, math, random, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DIM = 1536

def vec(text: str):
    rnd = random.Random(int.from_bytes(hashlib.sha256(text.encode()).digest()[:8], "big"))
    v = [rnd.uniform(-1, 1) for _ in range(DIM)]
    n = math.sqrt(sum(x * x for x in v)) or 1.0
    return [x / n for x in v]

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def read_body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            out = b""
            while True:
                size = int(self.rfile.readline().strip() or b"0", 16)
                if size == 0:
                    self.rfile.readline()
                    return out
                out += self.rfile.read(size)
                self.rfile.readline()
        return self.rfile.read(int(self.headers.get("Content-Length", 0)))

    def do_POST(self):
        body = json.loads(self.read_body() or b"{}")
        inp = body.get("input", [])
        inp = [inp] if isinstance(inp, str) else inp
        out = {"object": "list", "model": body.get("model", "text-embedding-3-small"),
               "data": [{"object": "embedding", "index": i, "embedding": vec(str(t))} for i, t in enumerate(inp)],
               "usage": {"prompt_tokens": 1, "total_tokens": 1}}
        data = json.dumps(out).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def log_message(self, *a):
        sys.stderr.write(repr(a) + chr(10))

ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
