# AWS Feature Testing Tracker (real credentials, phased)

Scope: reconcile-ai, EKA (enterprise-knowledge-assistant), ai-gateway, ops-agent, and the platform hub integration (Keycloak realm, contracts). rero is CUT (Q3.7, E-32) and appears only as a regression check that it stays disabled.

Companion documents:
- `END_TO_END_DEPLOYMENT_GUIDE.md` (this folder): how to deploy, expose live URLs and destroy.
- `AWS_SETUP_BILLING_DEPLOYMENT_GUIDE.md` (this folder): the original, longer reference. Where it conflicts with this tracker (region, NAT, model ids), **this tracker wins**; see "Account facts" below.
- `../testing/FEATURE_TESTING_GUIDE.md`: local feature tests and evidence rows (P1 to P21).

Status legend: `TODO` not started, `WIP` in progress, `PASS` done with evidence, `FAIL` ran and failed (note why), `SKIP` decided not to run (note why), `BLOCKED` waiting on something.
Cost legend: `FREE` no AWS charge, `CREDIT` small charge paid from credits, `$` needs explicit owner approval before running.

---

## 0. Account facts this tracker is built on

| Fact | Value | Effect |
|---|---|---|
| Account type | AWS (new), Free Plan, about USD 200 credits (100 sign-up + up to 100 activities), credits expire 12 months after sign-up | Free Plan ends after 184 days or when credits run out; account then closes, data kept 90 days. Acts as a hard spend cap. |
| Region | `ap-southeast-2` (Sydney) only | A RegionFloor SCP denies other regions. Every Terraform default (`ap-south-1`, Bedrock `us-east-1`) must change to `ap-southeast-2`. |
| Advanced features | Do **not** activate | Irreversible; removes spend limits and stops activity credits. |
| Credentials | `aws login --profile portfolio` (CLI v2.32+), 12-hour sessions | No long-term access keys. For older SDKs: `eval "$(aws configure export-credentials --profile portfolio --format env)"` in the current shell only. |
| NAT Gateway | Blocked by the Free Plan SCP | Fargate tasks run in public subnets with `assignPublicIp=ENABLED`, plus a free S3 gateway endpoint. Security groups stay closed except from the ALB. |
| Models | `apac.amazon.nova-micro-v1:0`, `apac.amazon.nova-lite-v1:0` (or in-region `amazon.nova-*-v1:0`); Titan embeddings V2 available | IAM must allow the inference-profile ARN and the foundation-model ARNs in all 6 APAC regions the profile routes to. |
| Bedrock quota | New Sydney accounts may show 0 RPM/TPM | Check Service Quotas (search "Nova"). If 0, request an increase before any Bedrock task. |
| Identity | Keycloak (platform realm) | Cognito access tokens lack `aud`; our contract depends on `aud`, `tenant_id`, `azp`. |
| Cost controls | AWS Budgets (USD 5 and USD 20 alerts), Cost Anomaly Detection, Billing page shows credits and days left | Spend Limit is Paid Plan only; not available to us. |

Never record the account id, access keys, session tokens, client secrets, or personal e-mail addresses in any evidence file. Mask them.

---

## Phase L: Local baseline (FREE, must be green before any AWS phase)

Goal: prove every feature that will be shown live already works on the laptop, so cloud sessions only test cloud-specific behaviour.

| ID | Project | Feature / check | How | Pass criterion | Cost | Status | Evidence |
|---|---|---|---|---|---|---|---|
| L1 | all | Repos clean and CI green on `main` | `scripts/check-repos.sh`; latest Actions run per repo | No uncommitted work; last run green | FREE | PASS | Repos checked locally 2026-12-05; Actions quota is limited so full local verify is used instead. |
| L2 | reconcile-ai | `mvn clean verify` (unit + IT, Testcontainers pgvector) | Docker running, JDK 21 | All tests pass | FREE | PASS | reconcile-ai `mvn verify` on PG17: 232 unit + 275 IT. |
| L3 | ai-gateway | `./mvnw verify` all modules | Docker running | All tests pass | FREE | PASS | ai-gateway `verify`: 925 tests, 5 skipped; gateway-api verify 252 after console hosting. |
| L4 | EKA | `pytest` (core) + edge `mvn verify` + UI build | Local Compose up | All pass; 5 real-model tests skipped (EKA-RM) | FREE | PASS | pytest 691 passed 5 skipped; edge 55 (2 skipped); UI 42. |
| L5 | ops-agent | `./mvnw verify` incl. `GatewayModeConfigTest` | Docker running | All pass | FREE | PASS | ops-agent verify 26 + 28. |
| L6 | platform | Realm import + contract schemas + compose render | `docker compose ... config`; P13 steps | Realm imports; schemas validate | FREE | PASS | Cloud realm and overlay render; clients and audiences checked. |
| L7 | integration | Full-stack login matrix (INT-3, P15) | Platform int Compose | Every client gets the expected `aud`/`tenant_id`; cross-tenant = 404 | FREE | PASS | Cloudlike smoke: client-credentials + PKCE tokens, wrong-aud refused, 401s (27/27). |
| L8 | integration | Golden path + EKA-down demo (P4) | `scripts/demo-golden-path.ps1` | Break RESOLVED via approval; audit chain valid; EKA down → fail-closed | FREE | PASS | Re-run 2026-12-05 on the free local stack (`scripts/golden/local-free.sh`: int4b stack, gateway on real-provider profile pointed at the local OpenAI stand-in `compose/golden/openai-mock.py`, no paid call). Happy path: knowledge OK, gateway ledger EXECUTED, route L1_APPROVAL, break RESOLVED via a different approver, audit chain valid (7 events). EKA down: knowledgeOutcome UNAVAILABLE (fail-open default), break still RESOLVED, chain valid (14 events); with `KNOWLEDGE_FAIL_CLOSED=true` the job ends FAILED / KNOWLEDGE_UNAVAILABLE and no model call is made. The stand-in returns valid proposal JSON, so the earlier plain-text JSON-parse failure no longer applies. Test data only, no real model output. |
| L9 | integration | Alertmanager → ops-agent OAuth2 (INT-2, P14) | int Compose | Correct secret delivers; wrong secret rejected | FREE | PASS | Cloudlike smoke: Alertmanager to ops-agent webhook delivered. |
| L10 | integration | Concurrency + 429 retry (INT-4, P17) | int4 scripts | Limits hold; no leak in logs/DBs | FREE | PASS | Re-run 2026-12-05 on int4b (fresh volumes, PG17). N=10: 10/10 SUCCEEDED, 202 on start. N=25 with `--retry-429`: 16 accepted, 9 refused 429 `Retry-After: 3` by the start limiter, 17 jobs SUCCEEDED, none stuck. Direct burst 40: EKA search 20x200 / 20x429 (`Retry-After: 1`), gateway chat 12x200 / 28x429 `TENANT_CONCURRENCY_LIMIT`. Leak scan (`leak.py`): 13 log files plus 40 tables in the reconcile and gateway databases, 0 hits for tokens, secrets and payload text. |
| L11 | all | Multi-arch images build (`linux/amd64,linux/arm64`) | `docker buildx build --platform linux/arm64 ...` per service | All images build for ARM64; containers start under emulation | FREE | PASS | All 8 app images built for linux/arm64 under QEMU via `build-push-images.sh --local` (keycloak 389 s, prometheus 35 s, alertmanager 15 s, ops-agent 70 s, ai-gateway 61 s, eka-edge 582 s, eka-core 527 s, reconcile-ai 1183 s); no Dockerfile changes, no arm64 wheel issues. `java -version` ran under linux/arm64 for ops-agent, ai-gateway and reconcile-ai (Temurin 21); eka-core reports aarch64. |
| L12 | all | Terraform static checks after the Sydney edits | `terraform fmt -check`, `validate`, `tflint`, `checkov` | No errors; no NAT resource remains | FREE | PASS | validate, test, tflint, checkov 0 failed: reconcile 173, gateway 195, EKA 274, shared root 6/6 and checkov 572+. |
| L13 | reconcile-ai, ai-gateway, EKA | LocalStack apply/destroy with the Sydney settings | `envs/localstack` | Apply and destroy clean | FREE | REPLACED | LocalStack community needs an auth token (exit 55) and lacks ECS/RDS/ELBv2; replaced by terraform test (mock providers) + validate + tflint + checkov. |
| L14 | rero | Stays disabled | `RERO_ENABLED=false` → 409 | 409 returned | FREE | PASS | Re-run 2026-12-05: live app with RERO off (default) answers POST `/api/v1/breaks/{id}/investigations` `{"mode":"RERO"}` with 409 `RERO_DISABLED`; `ReroDisabledByDefaultIT` 2/2 pass (409, no RERO bean, internal API 401 without keys). |
| L15 | platform | Local cloud-like HTTPS stack (`compose/cloudlike`, Caddy, `*.attestlab.localhost`) | `compose/cloudlike/README.md` smoke | Issuer, UIs + deep links, forwarded headers, tokens, 401s, Prometheus targets, Alertmanager webhook, shared log read | FREE | PASS | 27/27 PASS 2026-12-05; mock LLM limit under L8 |
| L16 | all | App config for cloud (A1 to A6): forward-headers, issuer, CORS origins, demo caps, same-origin UIs | Unit/IT + cloudlike smoke | Config present and tested | FREE | PASS | Verified 2026-12-05 |

Exit gate L: all rows PASS (or SKIP with reason). Record in `platform/docs/proof/local-baseline-<date>.md`.

---

## Phase A0: Account readiness (FREE)

| ID | Task | How | Pass criterion | Cost | Status |
|---|---|---|---|---|---|
| A0.1 | Root user has MFA; no root access keys | Console → Security credentials | MFA on, 0 keys | FREE | TODO |
| A0.2 | CLI v2.32+ and login | `aws --version`; `aws login --profile portfolio`; `aws configure set region ap-southeast-2 --profile portfolio` | Login succeeds | FREE | TODO |
| A0.3 | Identity check | `aws sts get-caller-identity --profile portfolio` | Returns an ARN (mask the account id in notes) | FREE | TODO |
| A0.4 | Budgets | USD 5 and USD 20 cost budgets with e-mail alerts at 50/80/100% | Two budgets visible | FREE | TODO |
| A0.5 | Cost Anomaly Detection | Monitor for all services, daily summary | Monitor active | FREE | TODO |
| A0.6 | Bedrock quotas | Service Quotas → Amazon Bedrock → search "Nova" (in-region and cross-region RPM/TPM) | Non-zero for Nova Micro and Lite | FREE | TODO |
| A0.7 | Free Plan clock | AWS Settings → Billing: note expiry date and credit balance | Date noted in the proof note | FREE | TODO |
| A0.8 | Activity credits (optional, +USD 100) | Explore AWS: Bedrock playground, RDS, DynamoDB, Lambda, Amplify (sample app only), page-2 items. Delete each resource after. | Credits shown as earned; no resource left | CREDIT (< 0.10) | TODO |
| A0.9 | Tags policy | Decide tags: `project`, `env=demo`, `owner=portfolio`, `ttl` | Written into tfvars | FREE | TODO |

Exit gate A0: login works, budgets live, Nova quota non-zero.

---

## Phase A1: Bedrock live smoke per project (CREDIT, each run needs owner OK)

Run from the laptop against real Bedrock; nothing deployed. Target spend for the whole phase: under USD 0.50.

| ID | Project | Feature | How | Pass criterion | Cost | Status | Tracker row |
|---|---|---|---|---|---|---|---|
| A1.1 | all | Free pre-checks | `aws bedrock list-foundation-models --by-provider amazon --region ap-southeast-2`; `aws bedrock list-inference-profiles` | Nova Micro/Lite and the `apac.` profiles listed | FREE | TODO | |
| A1.2 | all | One CLI Converse call | `aws bedrock-runtime converse --model-id apac.amazon.nova-micro-v1:0 --messages '[{"role":"user","content":[{"text":"Say OK"}]}]'` | Returns text and token usage | CREDIT | TODO | |
| A1.3 | reconcile-ai | `BedrockChatSmokeIT` (profile `bedrock`) | `BEDROCK_CHAT_MODEL=apac.amazon.nova-lite-v1:0`, `AWS_REGION=ap-southeast-2`, run the single IT | Investigation completes; `llm_call` row with tokens; break never auto-RESOLVED | $ | TODO | PQ1.2.6 / 4D.4 |
| A1.4 | ai-gateway | Governed call via Bedrock provider | Gateway local, provider = Bedrock, route to Nova Micro | Ledger row with cost; budget-deny test still 429 | $ | TODO | PQ1.2.6 / 11.9 |
| A1.5 | ai-gateway | Live Bedrock tool calling (GW-2 residual) | Runbook `docs/runbooks/bedrock-tool-calling-live.md` | Tool call round trip; audited | $ | TODO | GW-2 / E-62 |
| A1.6 | EKA | Real-model tests (EKA-RM) | `EKA_TEST_REAL_MODEL=1` with Bedrock config | 5 skipped tests pass; citations valid | $ | TODO | EKA-RM |
| A1.7 | ops-agent | Triage via gateway → Bedrock | Gateway local on Bedrock; forced alert | Run row, tool audit rows, summary text | $ | TODO | |
| A1.8 | ai-gateway | OpenAI vs Bedrock comparison | Same prompt set on both providers via the eval module | Table: latency p50/p95, tokens, cost, quality score | $ | TODO | PQ1.2.6 |

Exit gate A1: at least A1.2, A1.3, A1.4 PASS; spend under the USD 1 session cap; proof note written.

---

## Phase A2: Managed data services from the laptop (CREDIT)

Optional but cheap: proves the cloud data path before deploying services. Create, test, destroy within one hour.

| ID | Project | Feature | How | Pass criterion | Cost | Status |
|---|---|---|---|---|---|---|
| A2.1 | reconcile-ai | S3 audit anchoring with Object Lock (GOVERNANCE, 1 day) | Apply storage module only; run anchor + verify | Object locked; verify OK; delete needs `BypassGovernanceRetention` | CREDIT | TODO |
| A2.2 | ai-gateway | S3 usage export | Export job to a test bucket | Object written, encrypted | CREDIT | TODO |
| A2.3 | all | RDS PostgreSQL 16 + `CREATE EXTENSION vector` | `db.t4g.micro`, 20 GB gp3, Single-AZ, public access **off**, reach via a short-lived task or temporary `/32` SG rule | Extension created; Flyway/Alembic migrations run | CREDIT | TODO |
| A2.4 | all | Secrets Manager read by name | Put 1 secret, read via SDK | Value read; never printed | CREDIT | TODO |
| A2.5 | ops-agent / EKA | SES sandbox mail | Verify sender + recipient identity; send via SMTP creds | Mail received | CREDIT | TODO |

Exit gate A2: everything destroyed; Cost Explorer next day shows only cents.

---

## Phase A3: Per-project cloud deployment tests (CREDIT, approval per apply)

Each project deployed alone (deploy-record-destroy). Steps are in `END_TO_END_DEPLOYMENT_GUIDE.md` Part 3.

### A3-R reconcile-ai

| ID | Feature | Pass criterion | Status |
|---|---|---|---|
| A3-R1 | ECS service healthy behind ALB (2 tasks, ARM64) | Target group healthy; `/actuator/health/readiness` UP | TODO |
| A3-R2 | JWT + tenant scoping on the live URL | Tenant A token cannot read tenant B break (404) | TODO |
| A3-R3 | Evidence upload + hash dedup | Same file twice → one stored object | TODO |
| A3-R4 | AI investigation via Bedrock (or via gateway in A4) | Proposal drafted; citations verified; MANUAL_REVIEW when invalid | TODO |
| A3-R5 | Maker-checker approval + audit chain + S3 anchor | Chain valid; anchor object locked | TODO |
| A3-R6 | SSE stream through the ALB | Events arrive for > 60 s without drop (idle timeout 300 s) | TODO |
| A3-R7 | Rate limits on model endpoints | 429 after the configured limit | TODO |
| A3-R8 | Logs/metrics in CloudWatch | Log group with 1-day retention; JSON logs; no secrets | TODO |

### A3-G ai-gateway

| ID | Feature | Pass criterion | Status |
|---|---|---|---|
| A3-G1 | Service + console behind ALB | 9464 readiness UP; console PKCE login works | TODO |
| A3-G2 | Governed call → ledger + cost | One ledger row per call with model and tokens | TODO |
| A3-G3 | Budget enforcement | Over-budget tenant gets 429 | TODO |
| A3-G4 | Guardrails / injection block | Known attack prompt blocked and audited | TODO |
| A3-G5 | Redis-backed limits (ElastiCache or Redis task) | Limits shared across 2 tasks | TODO |
| A3-G6 | Alarms | 4 alarms OK; one forced alarm fires | TODO |

### A3-E EKA

| ID | Feature | Pass criterion | Status |
|---|---|---|---|
| A3-E1 | Migrate task, then api + worker + edge healthy | Health endpoints UP | TODO |
| A3-E2 | OIDC login (Keycloak) → internal ES256 token swap | UI login works; core rejects external token | TODO |
| A3-E3 | Ingest a small public document; hybrid search; cited answer | Answer with citations; verified mode works | TODO |
| A3-E4 | Tenant isolation (RLS) on live DB | Tenant B sees nothing of tenant A | TODO |
| A3-E5 | Streaming (SSE) through ALB | Fast mode streams tokens | TODO |
| A3-E6 | WAF rule (if enabled) | Test pattern blocked | TODO |

### A3-O ops-agent

| ID | Feature | Pass criterion | Status |
|---|---|---|---|
| A3-O1 | Service healthy; only ingress from Alertmanager SG on 8095 | Other sources time out | TODO |
| A3-O2 | Forced alert → triage run → e-mail (SES) | One run row, tool audit rows, one mail | TODO |
| A3-O3 | Tool outside allow-list refused | 403 recorded | TODO |
| A3-O4 | No provider key in task definition | Only gateway client secret injected | TODO |

Exit gate A3: each project's rows PASS once; proof note per repo; stack destroyed after each.

---

## Phase A4: Integrated platform on AWS (CREDIT, approval required)

| ID | Feature | Pass criterion | Status |
|---|---|---|---|
| A4.1 | One VPC, one ALB, path/host routing to all services | Each path reaches its service | TODO |
| A4.2 | Keycloak on Fargate imports `realm-platform.json` | Tokens for every client have expected `aud`/`tenant_id` | TODO |
| A4.3 | reconcile-ai → ai-gateway (aud `ai-gateway`) → Bedrock | Ledger row attributed to reconcile tenant | TODO |
| A4.4 | reconcile-ai → EKA knowledge lookup (429 retry policy) | Knowledge citations in proposal; EKA down → fail-closed | TODO |
| A4.5 | Alertmanager → ops-agent (oauth2) → gateway → SES | Forced alert produces one mail | TODO |
| A4.6 | Cross-tenant negative test on the live stack | 404 everywhere | TODO |
| A4.7 | Golden path end to end on live URLs | Same result as local L8 | TODO |
| A4.8 | Cost per golden path run | Number recorded from ledger + Cost Explorer | TODO |
| A4.9 | Destroy and verify nothing left | Section 3.5 stray-resource checks empty | TODO |

---

## Phase A5: Public live showcase (CREDIT, ongoing, approval required)

| ID | Task | Pass criterion | Status |
|---|---|---|---|
| A5.1 | Showcase mode chosen (see deployment guide Part 5) | Decision recorded | TODO |
| A5.2 | Demo accounts + per-tenant model budget (gateway) | Daily budget caps Bedrock spend (e.g. USD 0.20/day) | TODO |
| A5.3 | Schedule on/off (EventBridge Scheduler scales ECS to 0 and stops RDS) | Services off outside the window | TODO |
| A5.4 | Live URLs + README badges + LinkedIn post | Links open the app; login hint in README | TODO |
| A5.5 | Weekly cost review | Spend within plan; anomaly alerts quiet | TODO |
| A5.6 | Sunset plan before Free Plan end date | Destroy or upgrade decision made 2 weeks before expiry | TODO |

### Deploy-day owner checklist (Phase A, needs AWS; nothing below has been run)

Order of operations lives in `infra/terraform/README.md`. Tick each step and record evidence in the progress log.

1. Fill `terraform.tfvars` and `backend.hcl` (no account ids or secrets in git).
2. Bootstrap apply (state bucket, lock, OIDC).
3. Live apply with all services at 0 tasks.
4. `build-push-images` (ARM64 images to ECR).
5. Porkbun: ACM validation CNAME, then 5 host CNAMEs and the apex ALIAS to the ALB; set `acm_dns_validated=true` and apply again.
6. Run the db-bootstrap task, then the EKA migrate step.
7. Put the OpenAI key into `platform/reconcile-openai` by CLI (low spend limit on the key).
8. Check the Nova quota in Service Quotas (0 RPM on new accounts needs an increase request).
9. Set the demo user passwords via a temporary /32 admin allow-list, then remove it.
10. `live-up`, run the smoke checks, then `live-down`.
11. Destroy when idle for more than about 2 days (the identity needs `s3:BypassGovernanceRetention` to empty the Object Lock bucket).

---

## Progress log

| Date | Phase/IDs | Result | Spend (USD) | Evidence |
|---|---|---|---|---|
| 2026-12-05 | L1 to L16, E1, E3 | Local readiness verified (Phase L rows); LocalStack replaced; cloudlike smoke 27/27; all 8 images built for arm64 under QEMU (L11 PASS). L8, L10, L14 re-run after the PG17, forward-headers, baked-UI, MCP_ALLOWED_ORIGINS, OIDC_JWK_SET_URI and gateway-console changes: all PASS (free local stacks, no paid call); `compose/golden/openai-mock.py` and `scripts/golden/local-free.sh` added; GATEWAY_CACHE_KEY generation fixed for an MSYS path-conversion flake; old PG16 local volumes must be dropped before the older stacks start. Nothing run on AWS. | 0 | Local test output |
