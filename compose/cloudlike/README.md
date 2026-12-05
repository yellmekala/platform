# compose/cloudlike: the AWS live configuration, locally, behind HTTPS

Proves the live setup (`infra/terraform/live/services.tf`, `alb.tf`, `sql/bootstrap.sql`) works end to end before any
AWS use. Caddy stands in for the ALB; everything else mirrors the Fargate services: same env vars, ports, health
paths, Cloud-Map-style names (`gateway.platform.internal`, ...), one Postgres bootstrapped by the real `bootstrap.sql`.
No paid calls: ai-gateway uses its stub provider, EKA its fake chat model and local embeddings, reconcile-ai the
`mock-llm` profile, a dummy OpenAI key and a local fake embeddings endpoint. No Bedrock, no AWS credentials.

```
./up.sh            # secrets -> .env, localhost realm, thin images, app images (reuses local tags), compose up, wait
./smoke.sh         # PASS/FAIL per check (27 checks, about a minute)
./down.sh -v       # stop and delete volumes; images are kept
```

Needs Docker, bash, openssl, python 3 (stdlib only). Port 443 on 127.0.0.1 must be free. `*.localhost` names are pinned
to loopback by the smoke script; for a browser, `*.localhost` resolves to loopback on current OSes, and you trust
`ca/root.crt` (generated, git-ignored) to avoid warnings.

## Hosts (as the ALB host rules)

| Host | Upstream |
|---|---|
| `reconcile.attestlab.localhost` | reconcile:8080 |
| `eka.attestlab.localhost` | eka-edge:8080 (-> eka-core:8000, eka-worker) |
| `gateway.attestlab.localhost` | ai-gateway:8080 (health/metrics on 9464, not routed) |
| `auth.attestlab.localhost` | keycloak:8080 (health/metrics on 9000, not routed) |
| `agent.attestlab.localhost` | ops-agent:8095 |
| `attestlab.localhost` | static landing page (localhost copy of `landing/index.html`) |
| `echo.attestlab.localhost` | test-only header echo (not in AWS) |

Caddy sends `X-Forwarded-Proto/For/Host/Port`; `/actuator/prometheus` and `/metrics` answer 404 on every host;
Keycloak `/admin/*` and `/realms/master/*` answer 403 (the ALB rule with no allow-listed CIDR).

## Generated, git-ignored

`.env` (random secrets, reused on later runs; delete for fresh ones), `ca/` (local root CA for Caddy, so the JVM can
trust it), `generated/` (localhost realm = `keycloak/realm-platform.cloud.json` with `attestlab.pro` replaced by
`attestlab.localhost`, the localhost landing page, build contexts, JVM truststore). The real realm file is never edited.

## Images

`up.sh` reuses local tags if present, else builds: `reconcile-ai:local`, `ai-gateway:console-local` (gateway-api image
with the console), `eka-core:test`, `eka-edge:test` (`gateway/Dockerfile`), `ops-agent:local` (base). Override with
`IMG_RECONCILE`, `IMG_GATEWAY`, `IMG_EKA_CORE`, `IMG_EKA_EDGE`, `IMG_OPSAGENT_BASE`; `./up.sh --rebuild` forces a rebuild.
Thin images built here: `cloudlike/keycloak` (Dockerfile.cloud + localhost realm), `cloudlike/prometheus` (config + the
platform and ai-gateway rules), `cloudlike/alertmanager`, `cloudlike/ops-agent` (base + RUNBOOK). Tags are amd64 on this
machine; the arm64 images for Fargate are built separately.

## Deliberate differences from AWS

- Local Postgres instead of RDS: JDBC `sslmode=disable` instead of `require`; superuser master instead of `rds_superuser`.
- Stub provider instead of Bedrock (no `bedrock` profile, no `GATEWAY_BEDROCK_*`/egress variables).
- EKA: fake chat provider and local file storage (named volume) instead of Bedrock and S3. Embeddings are the real local
  model, downloaded from Hugging Face on first start (free; cached in the `eka-models` volume until `down.sh -v`).
- reconcile-ai: no S3 audit anchors; embeddings endpoint pointed at `openai-mock` (`SPRING_AI_OPENAI_BASE_URL`, not in
  services.tf); it reads OIDC keys from the internal JWKS URL (`OIDC_JWK_SET_URI`, no hairpin through the public issuer URL; `iss` is still
  checked as a string). Its JDK truststore still gets the Caddy root CA; that is only needed if `OIDC_JWK_SET_URI` is unset
  (discovery at the public issuer URL; on AWS that URL is the ALB with an ACM certificate).
- A named volume replaces the EFS access point (a `logs-init` job chowns it for the distroless gateway user).
- Mailpit is the SMTP sink for ops-agent mail.

## What the smoke test shows (and its limits)

All five hosts and the apex over verified TLS; Keycloak issuer exactly `https://auth.attestlab.localhost/realms/platform`;
UI index + deep links; auth-config issuers/client ids; forwarded headers (Caddy -> echo upstream, reconcile `Location`
header built from `X-Forwarded-*`, framework strategy on all JVM apps); client-credentials and auth-code+PKCE tokens
(claims decoded: iss/aud/tenant_id/roles); authenticated 200s and unauthenticated 401s on gateway, reconcile, EKA edge
(edge -> core -> db) and ops-agent; blocked metrics/admin paths; Prometheus targets up; a test alert straight to the
webhook and through Alertmanager (bearer token from env) recorded as ops-agent runs; the gateway's ECS JSON log
readable by ops-agent from a read-only mount.

Limits, stated plainly: the stub provider answers in plain text, so a reconcile investigation ends `FAILED`
(`MODEL_OUTPUT_NOT_VALID_JSON`) and an ops-agent triage run ends `FAILED` (`JsonParseException`) after reaching the
gateway. The checks prove the path (tokens, routing, ledger rows, EKA lookup, run recorded), not model quality.
