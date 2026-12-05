"""Local stand-in for OpenAI (POST /v1/embeddings and /v1/chat/completions) so the golden path runs with NO paid call.
Chat replies follow reconcile-ai's mock-llm keyword rules (fee -> FEE_OR_CHARGE 0.88, citing the evidence chunks found
in the prompt) as the JSON proposal the app expects. Test-only. Run: python compose/golden/openai-mock.py [port]"""
import hashlib, json, math, re, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DIM = 1536
BLOCK = re.compile(r"<<<EVIDENCE chunk_id=([0-9a-f-]{36})[^>]*>>>\n(.*?)\n<<<END_EVIDENCE>>>", re.S)


def vec(text):
    out, i = [], 0
    while len(out) < DIM:
        out.extend((b - 127.5) / 127.5 for b in hashlib.sha256(f"{i}:{text}".encode()).digest())
        i += 1
    out = out[:DIM]
    n = math.sqrt(sum(x * x for x in out)) or 1.0
    return [x / n for x in out]


def proposal(prompt):
    blocks = [(m.group(1), m.group(2).lower()) for m in BLOCK.finditer(prompt)]
    fee = [i for i, t in blocks if "fee" in t]
    if fee:
        d = ("FEE_OR_CHARGE", "An intermediary bank deducted a wire fee before crediting the account.",
             "Post the wire fee to the bank-charges expense account and match the net receipt.", 0.88, fee)
    else:
        d = ("UNKNOWN", "The provided evidence does not explain the variance.",
             "Request additional evidence from the counterparty.", 0.35, [])
    return json.dumps({"rootCause": d[0], "explanation": d[1], "recommendedAction": d[2],
                       "confidence": d[3], "citedChunkIds": d[4]})


class H(BaseHTTPRequestHandler):
    def _body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            raw = b""
            while True:
                n = int(self.rfile.readline().strip() or b"0", 16)
                if n == 0:
                    self.rfile.readline(); break
                raw += self.rfile.read(n); self.rfile.readline()
            return json.loads(raw or b"{}")
        return json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")

    def _send(self, obj):
        out = json.dumps(obj).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out))); self.end_headers(); self.wfile.write(out)

    def do_POST(self):
        b = self._body()
        if self.path.endswith("/embeddings"):
            inp = b.get("input", []); inp = [inp] if isinstance(inp, str) else inp
            self._send({"object": "list", "model": b.get("model", "text-embedding-3-small"),
                        "data": [{"object": "embedding", "index": i, "embedding": vec(str(t))} for i, t in enumerate(inp)],
                        "usage": {"prompt_tokens": 1, "total_tokens": 1}})
        else:
            prompt = "\n".join(str(m.get("content", "")) for m in b.get("messages", []))
            text = proposal(prompt)
            self._send({"id": "chatcmpl-local", "object": "chat.completion", "model": b.get("model", "gpt-4o-mini"),
                        "choices": [{"index": 0, "finish_reason": "stop", "message": {"role": "assistant", "content": text}}],
                        "usage": {"prompt_tokens": max(1, len(prompt) // 4), "completion_tokens": max(1, len(text) // 4),
                                  "total_tokens": max(2, (len(prompt) + len(text)) // 4)}})

    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b"ok")

    def log_message(self, *a):
        pass


ThreadingHTTPServer(("0.0.0.0", int(sys.argv[1]) if len(sys.argv) > 1 else 18090), H).serve_forever()
