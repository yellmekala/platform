# End-to-End Deployment Guide: local test to live URLs

Scope: reconcile-ai, EKA (enterprise-knowledge-assistant), ai-gateway, ops-agent, and the platform hub (Keycloak realm, contracts). rero is CUT (Q3.7, E-32) and stays disabled.

Goal: prove everything locally for free, deploy to AWS in a controlled way, and give LinkedIn viewers and hiring managers live URLs they can open.

This guide is documentation only. Nothing in it has been run against AWS. Every price is an estimate to verify.

**Reconciled 2026-12-05.** The repo facts that were previously open were checked locally and are resolved in the section "Reconciliation with reality (2026-12-05)" below; the later Parts have been aligned with it. No open items remain; what only AWS can answer is marked "verified on deploy day (tracker Phase A)". For the real order of operations read `infra/terraform/README.md` (bootstrap, live root, `live-up` / `live-down` / `live-status` / `build-push-images`). For the local rehearsal of the cloud topology (HTTPS, host routing, forwarded headers) use `compose/cloudlike/README.md`.

Companion documents (same folder):

- `AWS_FEATURE_TESTING_TRACKER.md`: the checklist. Its section 0 "Account facts" is authoritative and overrides the older guide.
- `AWS_SETUP_BILLING_DEPLOYMENT_GUIDE.md`: the older long reference. Where it mentions a NAT gateway, region `ap-south-1` or `us-east-1`, or Bedrock in `us-east-1`, it is outdated.
- `../testing/FEATURE_TESTING_GUIDE.md`: local tests P1 to P21.

Conventions: `<ACCOUNT_ID>`, `<SHA>`, `<STATE_BUCKET>`, `<DOMAIN>` are placeholders. Never write real account ids, keys, tokens, secrets, personal e-mails or handles into any file in a repo.

---

# Part 0. Overview

## 0.1 The projects

| Project | Role | Stack | Port / health | Cloud path |
|---|---|---|---|---|
| reconcile-ai | System of record for reconciliation breaks, AI investigation, audit chain | Java 21, Spring Boot 3.x, Postgres + pgvector, Spring AI, Angular UI | 8080; `/actuator/health/readiness` | Shared root `platform/infra/terraform` |
| ai-gateway | Governed chat gateway: ledger, budgets, routing, guardrails, console | Java, Postgres 17, Redis, Bedrock provider | 8080 API, 9464 management | Shared root `platform/infra/terraform` (never applied) |
| EKA | Retrieval service: Python/FastAPI core, Java edge, worker | Python, Spring Cloud Gateway, Postgres + pgvector, Redis, S3 | Edge 8080 (mgmt 8081), core 8000 | Shared root `platform/infra/terraform` |
| ops-agent | LangChain4j incident triage; calls the gateway, never a provider | Java, Postgres, read-only tools, SES mail | 8095; `/actuator/health` | Shared root `platform/infra/terraform`; image from `platform/ops-agent-cloud/Dockerfile` |
| platform | Keycloak realm, contracts, Compose, tracker | Realm JSON, JSON Schemas | Keycloak 8080 (management 9000) in container | Owns the shared root `platform/infra/terraform` |
| rero | Experiment, CUT | Python | none | None. Must stay disabled (`RERO_ENABLED=false` gives 409) |

## 0.2 Target architecture (one stack, public subnets only)

```
                       Internet (HTTP now, HTTPS when a domain exists)
                                      |
                     +----------------v-----------------+
                     |  ALB (one) idle timeout 300 s    |  host rules      
                     +--+-----+-------+-------+------+--+
              reconcile. | eka. | gateway. | auth. |
                         v       v           v        v
                 +-----------+ +-------+ +----------+ +----------+
                 | reconcile | |  EKA  | |ai-gateway| | Keycloak |
                 |  :8080    | | edge  | | :8080    | | :8080    |
                 |  x1-2     | | :8080 | | :9464    | | x1       |
                 +-----+-----+ +---+---+ +----+-----+ +----+-----+
   Fargate ARM64        |           |          |            |
   assignPublicIp=ON    |   ops-agent :8095 (SG: only Alertmanager SG)
   (no NAT)             |           |          |            |
        +---------------+-----------+----------+------------+
        |                                                    |
   +----v-----------------------------+      +---------------v--------+
   | RDS db.t4g.micro PG17, ONE       |      | Redis: small Fargate   |
   | instance, one database + one role|      | task (no ElastiCache), |
   | per service (not public)         |      | password, DB 0 and 1   |
   +----------------------------------+      +------------------------+

   S3 gateway endpoint (free)    S3: reconcile anchor bucket (Object Lock
   Secrets Manager               GOVERNANCE, 1 day), EKA files bucket
   CloudWatch Logs (1-day retention)
   Bedrock: apac.amazon.nova-micro / nova-lite profiles (task role of gateway,
            and EKA task role until EKA is routed through the gateway)
   SES sandbox: ops-agent summary mail (optional, OPSAGENT_SMTP_HOST)
   Manual window: scripts/live-up.sh and live-down.sh (task counts, RDS start/stop)
   Prometheus + Alertmanager Fargate tasks (no Loki); EFS holds the gateway log file
```

Key point: there is no NAT gateway (the Free Plan SCP blocks it). Tasks sit in public subnets with a public IP, so they can pull images and reach Bedrock. Safety comes from security groups, not from private subnets: nothing accepts traffic except the ALB.

## Reconciliation with reality (2026-12-05)

All items below were verified locally on 2026-12-05. Nothing was run on AWS.

| Earlier open item | Resolution |
|---|---|
| Database version | PostgreSQL 17 everywhere (tests and the shared RDS PG17 `db.t4g.micro`). reconcile-ai `mvn verify`: 232 unit + 275 IT; ai-gateway `verify`: 925 tests, 5 skipped. The PG16 note in Part 4.3 is obsolete. |
| Migrations (Flyway on start vs one-off) | The Terraform provides a `db-bootstrap` one-off ECS task (creates per-service databases, roles, `vector` extension) and an EKA migrate step. JVM services run Flyway on startup after bootstrap. |
| Keycloak image | Thin image with the cloud realm baked in (`keycloak/Dockerfile.cloud`, `keycloak/realm-platform.cloud.json`, env from `keycloak/cloud.env.example`, overlay `compose/docker-compose.cloud.yml`). Issuer `https://auth.attestlab.pro/realms/platform`. Clients: `reconcile-ui` (aud `reconcile-api`, redirect `/auth/callback`), `eka-ui` (aud `eka-api`, redirect `/callback`, post-logout `/login`), `gateway-console` (aud `ai-gateway`). Four demo users (analyst: RECON_ANALYST + SECURITY_AUDITOR; viewer: OPS_RUN_VIEWER + APPROVER_L1); passwords are set at deploy, never committed. |
| ops-agent observability | Prometheus and Alertmanager run on Fargate. Loki is dropped (ops-agent has no Loki client); gateway file logs are shared to ops-agent through EFS. The runbook is baked into the `ops-agent-cloud` image. Health checks use liveness. |
| Routing | ALB host routing (one host per service under the wildcard ACM certificate, gated by `acm_dns_validated`), Cloud Map namespace `platform.internal` for service-to-service calls. Landing page is an ALB fixed response (`landing/index.html`, 773 bytes). |
| UI hosting | Same origin, no separate static host: reconcile-ai UI inside its image (`SpaFallbackController`), EKA UI inside the `eka-edge` image (runtime `/api/v1/auth/config`), gateway console inside the `gateway-api` image (`/console-config.js`). |
| Proxy and CORS | Forward-headers strategy in all JVM apps; uvicorn proxy headers in EKA core (`FORWARDED_ALLOW_IPS`); `MCP_ALLOWED_ORIGINS` (reconcile) and `GATEWAY_CONSOLE_ORIGINS` (gateway, wildcard rejected). |
| JWKS | Apps fetch keys over the internal Keycloak URL (`http://keycloak.platform.internal:8080/realms/platform/protocol/openid-connect/certs`) while the issuer stays the public URL. reconcile-ai uses the internal JWKS URL via `OIDC_JWK_SET_URI` like the other apps (`GATEWAY_JWT_JWK_SET_URI`, `EKA_EDGE_OIDC_JWK_SET_URI`, `OPSAGENT_JWT_JWK_SET_URI`); `OIDC_ISSUER_URI` stays the public issuer. |
| Demo caps | `GATEWAY_BUDGET_DEFAULT_COST_CEILING_USD=0.20`, `GATEWAY_RATE_LIMIT_RPS=2`, `GATEWAY_RATE_LIMIT_BURST=5`. |
| Terraform per repo | Sydney, no NAT (reconcile-ai keeps an `enable_nat=false` toggle), public-IP tasks, ARM64, ALB idle 300 s, destroy-safety, Bedrock IAM limited to 6 APAC regions. `validate`, `test`, `tflint`, `checkov`: 0 failed (reconcile-ai 173 tests passed, gateway 195, EKA 274). |
| Shared live root | `platform/infra/terraform` (bootstrap + live + `modules/service`): 10 Fargate services, one RDS PG17, Prometheus + Alertmanager, budgets USD 5 / 20. checkov 572+ passed 0 failed, `terraform test` 6/6, tflint clean. |
| Embeddings | reconcile-ai embeddings stay on OpenAI. The owner puts the key into the secret `platform/reconcile-openai` via CLI; set a low spend limit on that key. |
| LocalStack (L13) | The community image now requires an auth token (exit 55) and lacks ECS, RDS and ELBv2 anyway. Replaced by `terraform test` with mock providers + `validate` + `tflint` + `checkov`. |
| ARM64 (L11) | keycloak, prometheus, alertmanager, ops-agent, ai-gateway, eka-edge, eka-core built for `linux/arm64` under QEMU; `java -version` ran on arm64. reconcile-ai arm64: verified on deploy day at the first `scripts/build-push-images.sh` run (tracker Phase A). |
| Local cloud-like rehearsal (E3) | `compose/cloudlike` (Caddy, `*.attestlab.localhost`): smoke 27/27 PASS (issuer, UIs and deep links, forwarded headers, client-credentials and PKCE tokens, 401s, wrong-aud refused, Prometheus targets, Alertmanager to ops-agent webhook, shared log read). Limit: the mock LLM returns plain text, so investigation/triage runs end FAILED on JSON parse; the path is proven, not model output. |
| Test totals | ops-agent verify 26 + 28; EKA edge 55 (2 skipped), pytest 691 passed 5 skipped, UI 42; gateway-api verify 252 after console hosting. |

---

## 0.3 Decisions

| Decision | Choice | Why |
|---|---|---|
| Region | `ap-southeast-2` (Sydney) only | A RegionFloor SCP denies other regions |
| Advanced features | Never activate | Irreversible; removes spend limits and stops activity credits |
| Plan | Free Plan, about USD 200 credits | Acts as a hard cap; ends after 184 days or when credits run out |
| Identity | Keycloak (platform realm) | Cognito access tokens lack `aud`; our contract needs `aud`, `tenant_id`, `azp` |
| Compute | ECS Fargate, ARM64 | No cluster to manage; ARM is about 20% cheaper; fewer leftovers than EKS |
| Front door | ALB, not API Gateway | API Gateway HTTP API has a 29 s limit that breaks SSE; ALB idle timeout set to 300 s |
| Database | One RDS db.t4g.micro, PG17, one database and role per service | Cheapest; pgvector needs `CREATE EXTENSION vector` |
| Network | One VPC, public subnets, S3 gateway endpoint | NAT blocked; interface endpoints cost 0.01/hr/AZ each |
| Models | `apac.amazon.nova-micro-v1:0`, `apac.amazon.nova-lite-v1:0` | Available in Sydney through APAC inference profiles |
| Kafka/MSK | Do not deploy; flags stay off | Cost |
| Credentials | `aws login --profile portfolio` (12 h sessions) | No long-term keys |

---

# Part 1. Local testing (free)

Maps to tracker Phase L (L1 to L14). Do all of Part 1 before spending anything.

## 1.1 Prerequisites

| Tool | Check | Note |
|---|---|---|
| JDK 21 and Maven | `java -version`, `mvn -v` | Paths on this machine are not on the default PATH (see build environment note) |
| Docker Desktop with buildx | `docker version`, `docker buildx ls` | Needed for multi-arch builds and Testcontainers |
| Python 3.12 | `python --version` | EKA core |
| Node 20+ | `node -v` | UI builds |
| Terraform, tflint, checkov | `terraform -version` | Static checks only |
| AWS CLI v2.32+ | `aws --version` | Only for Part 2 onward |

## 1.2 Run each project locally

| # | Task | Command | Pass | Tracker |
|---|---|---|---|---|
| 1 | Repos clean, CI green | `scripts/check-repos.sh` (platform) | No uncommitted work, last run green | L1 |
| 2 | reconcile-ai | `cd reconcile-ai && mvn clean verify` | All unit + IT tests pass | L2 |
| 3 | ai-gateway | `cd ai-gateway && ./mvnw verify` | All modules pass | L3 |
| 4 | EKA | `pytest`; edge `mvn verify`; UI build | Pass; 5 real-model tests skipped (EKA-RM) | L4 |
| 5 | ops-agent | `cd ops-agent && ./mvnw verify` | Pass, includes `GatewayModeConfigTest` | L5 |

## 1.3 Platform integration compose

1. `cd platform` and render: `docker compose -f compose/int/compose.yaml config` (overrides in `compose/int/` and `compose/int4/`). Pass: no errors (L6).
2. Start the stack: `docker compose -f compose/int/compose.yaml up -d`.
3. Realm import check: get a token per client, decode, confirm `aud`, `tenant_id`, `azp` (P13, P15). Cross-tenant requests must return 404 (L7).
4. Alertmanager to ops-agent OAuth2: correct secret delivers, wrong secret is rejected (P14, L9).
5. Concurrency and 429 retry (P17, L10).
6. rero check: with `RERO_ENABLED=false` the endpoint returns 409 (L14).

Local reference ports: Keycloak 8190, EKA edge 8080, ai-gateway 8280, reconcile-ai 8085, reconcile Postgres 5433.

## 1.4 Golden path

Run `scripts/demo-golden-path.ps1`. Expected: a break is RESOLVED only after maker-checker approval; the audit chain verifies; with EKA stopped, the knowledge step fails closed (P4, L8). Save the output; you will compare it with the live run in Part 5.

## 1.5 Multi-arch images (L11)

Fargate tasks will run ARM64. Prove each image builds for it:

```
docker buildx create --use --name multiarch 2>/dev/null || docker buildx use multiarch
docker buildx build --platform linux/arm64 -t <service>:arm-test --load .
docker run --rm -p 18080:8080 <service>:arm-test     # starts under emulation
```

Pass: image builds and the health endpoint answers. Repeat for reconcile-ai, ai-gateway (`gateway-api/Dockerfile`), EKA core, EKA edge, ops-agent, and the Keycloak image if you build a custom one. Python wheels with native code are the usual ARM failure; EKA core and edge built for `linux/arm64` without wheel problems (2026-12-05). Cloud images: `keycloak/Dockerfile.cloud`, `observability/cloud/prometheus`, `observability/cloud/alertmanager`, `ops-agent-cloud/Dockerfile`.

## 1.6 Terraform static checks (L12)

In each Terraform root (`infra/terraform/bootstrap` and `infra/terraform/live`; `live` also has `terraform test` with the AWS provider mocked):

```
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
tflint
checkov -d .
grep -rn "aws_nat_gateway" .      # must print nothing
```

## 1.7 LocalStack (L13)

Replaced. The community LocalStack image needs an auth token and lacks ECS, RDS and ELBv2, so L13 is covered by `terraform test` (mock providers), `validate`, `tflint` and `checkov` from 1.6. For the cloud topology (HTTPS, host routing, forwarded headers) rehearse locally with `compose/cloudlike/README.md` (`up.sh`, `smoke.sh`).

## 1.8 Verification gate L

| Item | Detail |
|---|---|
| Gate | All L1 to L14 PASS or SKIP with reason |
| Rollback | Nothing exists in AWS; fix and rerun |
| Evidence | `platform/docs/proof/local-baseline-<date>.md` |

---

# Part 2. AWS account foundation

Maps to tracker Phase A0. All free. Do these once.

## 2.1 Login and profile

1. Root user: turn on MFA, delete any root access keys (A0.1).
2. `aws --version` must be 2.32 or newer.
3. `aws login --profile portfolio`
4. `aws configure set region ap-southeast-2 --profile portfolio`
5. `aws sts get-caller-identity --profile portfolio` (A0.3). Mask the account id in any note.
6. Older SDKs only: `eval "$(aws configure export-credentials --profile portfolio --format env)"` in the current shell. Never write it to a file.

Sessions last 12 hours. `ExpiredToken` means run `aws login --profile portfolio` again.

## 2.2 Budgets and anomaly detection (A0.4, A0.5)

Console: Billing, Budgets. Create two monthly cost budgets, USD 5 and USD 20, with alerts at 50, 80 and 100 percent to your e-mail (do not paste the address into docs). Then Cost Anomaly Detection: one monitor for all services, daily summary. The Spend Limit feature is Paid Plan only, so it is not available.

## 2.3 Quotas, credits, clock (A0.6 to A0.8)

1. Service Quotas, Amazon Bedrock, search "Nova". Check in-region and cross-region RPM and TPM for Nova Micro and Lite. If 0, request an increase now; it can take days.
2. Billing page: note credits and Free Plan expiry date.
3. Optional +USD 100: complete Explore AWS activities (Bedrock playground, RDS, DynamoDB, Lambda, Amplify sample). Delete each resource afterwards. Expected cost under USD 0.10.
4. Credits expire 12 months after sign-up. Credits do not pay for domain registration; the domain is at Porkbun and Route 53 is not used.

## 2.4 Tags

Use on everything: `project=portfolio-platform`, `env=demo`, `owner=portfolio`, `ttl=<date>`. Put them in `default_tags` of the AWS provider.

## 2.5 Terraform state bucket

One private bucket for all state. Create once, by CLI (no Terraform for the bucket that holds Terraform state):

```
export AWS_PROFILE=portfolio AWS_REGION=ap-southeast-2
aws s3api create-bucket --bucket <STATE_BUCKET> --region ap-southeast-2 \
  --create-bucket-configuration LocationConstraint=ap-southeast-2
aws s3api put-bucket-versioning --bucket <STATE_BUCKET> --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket <STATE_BUCKET> --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-public-access-block --bucket <STATE_BUCKET> --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

Backend block (no DynamoDB table; native S3 locking):

```
terraform init \
  -backend-config="bucket=<STATE_BUCKET>" \
  -backend-config="key=<service>/demo.tfstate" \
  -backend-config="region=ap-southeast-2" \
  -backend-config="encrypt=true" \
  -backend-config="use_lockfile=true"
```

Keep this bucket after destroy. State can hold secrets, so it stays private and encrypted.

## 2.6 Account guard

Create a git-ignored `owner.auto.tfvars` in each Terraform root:

```
allowed_account_ids = ["<ACCOUNT_ID>"]
```

and in the provider block `allowed_account_ids = var.allowed_account_ids`. This stops an apply against the wrong account. Confirm `*.auto.tfvars` and `terraform.tfvars` are in `.gitignore` (confirmed: both are in `platform/.gitignore`).

## 2.7 ECR repositories

One repository per image, created by Terraform or CLI:

| Repo | Image |
|---|---|
| `reconcile-ai` | reconcile-ai API |
| `ai-gateway` | gateway-api |
| `eka-core`, `eka-edge` | EKA (worker reuses core) |
| `ops-agent` | ops-agent |
| `keycloak`, `prometheus`, `alertmanager` | thin images with realm / scrape config / route baked in |

Settings: `force_delete = true` (so destroy works with images inside), tag immutability on, scan on push, lifecycle policy keeping the last 5 images (`live/ecr.tf`; ops-agent has a base and a cloud image per build):

```
{"rules":[{"rulePriority":1,"description":"keep last 5","selection":{"tagStatus":"any","countType":"imageCountMoreThan","countNumber":5},"action":{"type":"expire"}}]}
```

## 2.8 GitHub OIDC deploy role

1. Look up the provider first: `aws iam list-open-id-connect-providers`. If `token.actions.githubusercontent.com` exists, use a Terraform `data` source for it. Create it only if missing (only one per account is allowed).
2. Role trust policy: subject restricted to your repository and the `main` branch (`repo:<OWNER>/<REPO>:ref:refs/heads/main`), audience `sts.amazonaws.com`.
3. Permissions: ECR push, plus read-only plan access. Apply stays an owner action with `aws login` (no CI apply).
4. Note: GitHub Actions quota is about 90 percent used. Do not add CI runs for deploys; build locally and push by hand, or run CI once with `[skip ci]` on doc commits.

## 2.9 IAM policy for the APAC inference profiles

The task role of the gateway (and of EKA until it is routed through the gateway) needs two things: the inference profile in Sydney, and the underlying foundation models in every APAC region the profile may route to. Missing any one gives AccessDenied at random, depending on routing.

```
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "InvokeApacInferenceProfiles",
      "Effect": "Allow",
      "Action": ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"],
      "Resource": [
        "arn:aws:bedrock:ap-southeast-2:<ACCOUNT_ID>:inference-profile/apac.amazon.nova-micro-v1:0",
        "arn:aws:bedrock:ap-southeast-2:<ACCOUNT_ID>:inference-profile/apac.amazon.nova-lite-v1:0"
      ]
    },
    {
      "Sid": "InvokeUnderlyingFoundationModels",
      "Effect": "Allow",
      "Action": ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"],
      "Resource": [
        "arn:aws:bedrock:ap-northeast-1::foundation-model/amazon.nova-micro-v1:0",
        "arn:aws:bedrock:ap-northeast-2::foundation-model/amazon.nova-micro-v1:0",
        "arn:aws:bedrock:ap-northeast-3::foundation-model/amazon.nova-micro-v1:0",
        "arn:aws:bedrock:ap-south-1::foundation-model/amazon.nova-micro-v1:0",
        "arn:aws:bedrock:ap-southeast-1::foundation-model/amazon.nova-micro-v1:0",
        "arn:aws:bedrock:ap-southeast-2::foundation-model/amazon.nova-micro-v1:0",
        "arn:aws:bedrock:ap-northeast-1::foundation-model/amazon.nova-lite-v1:0",
        "arn:aws:bedrock:ap-northeast-2::foundation-model/amazon.nova-lite-v1:0",
        "arn:aws:bedrock:ap-northeast-3::foundation-model/amazon.nova-lite-v1:0",
        "arn:aws:bedrock:ap-south-1::foundation-model/amazon.nova-lite-v1:0",
        "arn:aws:bedrock:ap-southeast-1::foundation-model/amazon.nova-lite-v1:0",
        "arn:aws:bedrock:ap-southeast-2::foundation-model/amazon.nova-lite-v1:0"
      ]
    }
  ]
}
```

Notes:

- The profile routes across ap-northeast-1/2/3, ap-south-1, ap-southeast-1/2. The SCP only blocks other regions for direct calls you make; the profile call is made from Sydney. Whether the SCP also blocks the routed hop is verified on deploy day (tracker Phase A, smoke call A1.2).
- Titan Embeddings V2 (if used) needs its own foundation-model ARN in Sydney.
- Only the gateway should hold these rights long term.

## 2.10 Gate A0

| Item | Detail |
|---|---|
| Gate | Login works; two budgets visible; anomaly monitor active; Nova quota non-zero; expiry date noted |
| Rollback | Delete budgets or monitors in the console; nothing else created |
| Evidence | `platform/docs/proof/aws-foundation-<date>.md` (masked: no account id) |

---

# Part 3. Terraform checklist (all implemented in the shared root)

Status 2026-12-05: every item is implemented in `platform/infra/terraform` (`live/` and `modules/service/`) and checked statically (`validate`, `terraform test`, `tflint`, `checkov`). Nothing has been applied; the owner reads each plan first (Part 9).

| # | Change | Where (verified) | Status |
|---|---|---|---|
| 3.1 | `region` default `ap-southeast-2`; no `ap-south-1` or `us-east-1` | `live/variables.tf` | Done |
| 3.2 | Model ids `apac.amazon.nova-lite-v1:0` / `apac.amazon.nova-micro-v1:0`; gateway routing `GATEWAY_ROUTING_MODELS` (default `bedrock-nova-micro`) | `live/variables.tf`, `live/services.tf` | Done |
| 3.3 | No NAT gateway, NAT EIP or private route tables | `live/network.tf` | Done |
| 3.4 | Public subnets, `assign_public_ip = true` | `modules/service/main.tf` | Done |
| 3.5 | Free S3 gateway endpoint; no interface endpoints | `live/network.tf` | Done |
| 3.6 | `recovery_window_in_days = 0` on secrets | `live/secrets.tf` | Done |
| 3.7 | RDS `skip_final_snapshot = true`, `delete_automated_backups = true`, `deletion_protection = false`, `backup_retention_period = 1`, parameter `rds.force_ssl = 1` | `live/rds.tf` | Done |
| 3.8 | Explicit log group per service, 1-day retention (`log_retention_days`), `/ecs/platform-<service>` | `modules/service/main.tf`, `live/db_bootstrap.tf` | Done |
| 3.9 | ECR `force_delete = true`, immutable tags, keep the last 5 images | `live/ecr.tf` | Done (5, not 3) |
| 3.10 | Anchor bucket Object Lock GOVERNANCE 1 day with `force_destroy = true` (provider deletes all versions with governance bypass); EKA files bucket also `force_destroy` | `live/storage.tf` | Done |
| 3.11 | `runtime_platform` ARM64 / LINUX on every task definition | `modules/service/main.tf` | Done |
| 3.12 | cpu/memory: JVM services and Keycloak 512/1024; EKA core 1024/2048; Redis, Prometheus, Alertmanager 256/512; `initial_desired_count` (then the scripts own the count) | `live/services.tf` | Done |
| 3.13 | ALB `idle_timeout = 300` | `live/alb.tf` | Done |
| 3.14 | No ElastiCache (Redis is a Fargate task running `redis-server --requirepass`, no persistence); no ADOT sidecar; Container Insights `disabled`; no WAF; AWS-managed keys, not CMKs | `live/services.tf`, `live/ecs.tf`, `live/alb.tf` | Done |
| 3.15 | ALB SG: 80/443 from the world; one shared tasks SG accepts the ALB on 8080, 8081, 8095, 9000, 9464 and itself on the intra-service ports; RDS 5432 and EFS 2049 from tasks only | `live/security.tf` | Done (coarser than the matrix in 5.2) |
| 3.16 | Shared root: VPC, ALB, RDS, Redis, Keycloak, gateway, reconcile, EKA (edge, core, worker), ops-agent, Prometheus, Alertmanager (10 services) | `live/*.tf`, `modules/service/` | Done |
| 3.17 | Alertmanager on AWS: Fargate task, one route to ops-agent `POST /alerts` with a bearer token | `live/services.tf`, `observability/cloud/alertmanager/` | Done |
| 3.18 | Provider `default_tags`: `project`, `env`, `owner`, `ttl`, `managedby` | `live/versions.tf` | Done |

The three app repos keep their own Terraform roots (own VPC; EKA takes an existing VPC) for single-project tests. For the integrated run and the live showcase use only the shared root; Part 4 describes each service as that root deploys it.

---

# Part 4. Per-project deployment phases

Common pattern for every project (deploy, record, destroy):

1. Build and push a multi-arch image tagged with the git sha.
2. `terraform plan -out=tfplan`, read it, then STOP for owner approval.
3. `terraform apply tfplan`.
4. Run the one-off database tasks (`db-bootstrap`, EKA migrate) once.
5. Smoke tests, evidence, destroy.

Common image commands (replace `<SERVICE>`):

```
export AWS_PROFILE=portfolio AWS_REGION=ap-southeast-2
ACCT=$(aws sts get-caller-identity --query Account --output text)
REG=$ACCT.dkr.ecr.ap-southeast-2.amazonaws.com
SHA=$(git rev-parse --short HEAD)
aws ecr get-login-password | docker login --username AWS --password-stdin $REG
docker buildx build --platform linux/arm64 -t $REG/<SERVICE>:$SHA --push .
aws ecr describe-images --repository-name <SERVICE> --image-ids imageTag=$SHA
```

ARM64-only is enough for Fargate. Build `linux/amd64,linux/arm64` only if you also want the image to run on a normal laptop from ECR. Never print `$ACCT` into notes.

Common smoke commands:

```
aws ecs describe-services --cluster <CLUSTER> --services <SERVICE> \
  --query 'services[0].{desired:desiredCount,running:runningCount,events:events[0].message}'
aws elbv2 describe-target-health --target-group-arn <TG_ARN>
aws logs tail /ecs/platform-<SERVICE> --since 10m
curl -s https://<service>.<DOMAIN>/actuator/health/readiness   # or terraform output public_urls
```

## 4.1 reconcile-ai

What it needs:

| Item | Detail |
|---|---|
| Runtime | Java 21 image, UID 10001, port 8080 |
| Database | PG17 + pgvector on the shared RDS; owner role `reconcile` (`DB_USER`, Flyway) and app role `reconcile_app` (`DB_APP_USER`, row-level security) |
| Optional | Redis is not wired on AWS (`CACHE_ENABLED=false`); S3 anchor bucket (`reconcile_audit_anchor_enabled`); gateway (`GATEWAY_ENABLED`); EKA (`KNOWLEDGE_ENABLED`) |
| Embeddings | Locked to OpenAI: `OPENAI_API_KEY` from secret `platform/reconcile-openai`, put by CLI (paid call, owner OK, low spend limit). No Bedrock/Titan alternative |
| Task size | cpu 512 / memory 1024, ARM64, desired 1 (set 2 by hand for the A3-R1 test); health `/actuator/health/liveness` on the ALB target group |

Env var names (values never in docs): `DB_URL`, `DB_USER`, `DB_APP_USER`, `AWS_REGION`, `BEDROCK_CHAT_MODEL`, `OPENAI_CHAT_MODEL`, `OIDC_ISSUER_URI`, `OIDC_AUDIENCE`, `AUDIT_ANCHOR_ENABLED`, `AUDIT_ANCHOR_S3_BUCKET`, `AUDIT_ANCHOR_S3_REGION`, `AUDIT_ANCHOR_LOCK_MODE`, `AUDIT_ANCHOR_RETENTION_DAYS`, `AUDIT_ANCHOR_KEY_ID`, `SSE_FANOUT`, `REDIS_HOST`, `REDIS_PORT`, `GATEWAY_ENABLED`, `GATEWAY_BASE_URL`, `GATEWAY_TOKEN_URI`, `GATEWAY_CLIENT_ID`, `KNOWLEDGE_ENABLED`, `EKA_BASE_URL`, `KNOWLEDGE_TOKEN_URI`, `KNOWLEDGE_FAIL_CLOSED`, `RERO_ENABLED` (must be false), `KAFKA_ENABLED` (false). Also set by Terraform: `OIDC_JWK_SET_URI` (internal JWKS, like the other apps), `RECONCILE_SECURITY_UI_CLIENT_ID`, `MCP_ALLOWED_ORIGINS`, `GATEWAY_TOKEN_SCOPE`. Spring profile: `mock-llm` when chat goes through the gateway (`reconcile_chat_route = "gateway"`, default), `bedrock` otherwise.

Secrets: JSON secret `platform/reconcile` (keys behind `DB_PASSWORD`, `DB_APP_PASSWORD`, `KC_SVC_TENANT_A_SECRET`, `KC_SVC_TENANT_B_SECRET`, `AUDIT_ANCHOR_PRIVATE_KEY`, `AUDIT_ANCHOR_PUBLIC_KEY`) and `platform/reconcile-openai` (`OPENAI_API_KEY`). Injected through the task definition `secrets` block, never plain `environment`.

Steps:

1. Build and push: `scripts/build-push-images.sh` (set `RECONCILE_AI_DIR`), then set `default_image_tag`.
2. Terraform: `cd platform/infra/terraform/live` (init, plan, STOP for owner approval, apply per `infra/terraform/README.md`). reconcile-ai is host `reconcile.<DOMAIN>`.
3. Put the OpenAI key: `aws secretsmanager put-secret-value --secret-id platform/reconcile-openai --secret-string "$OPENAI_API_KEY"` from the shell, never from a file.
4. Database: run `db_bootstrap_run_task_command` once (creates `reconcile`, `reconcile_app`, extensions `vector`, `hstore`, `uuid-ossp`). Flyway then runs at start under the owner role; no separate migrate task.
5. `scripts/live-up.sh`, or `aws ecs update-service --cluster platform --service <S> --force-new-deployment`.
6. Smoke tests below.

Verification gate (tracker A3-R):

| ID | Check | Pass |
|---|---|---|
| A3-R1 | 2 tasks ARM64, target group healthy | `/actuator/health/readiness` UP |
| A3-R2 | Tenant A token reads tenant B break | 404 |
| A3-R3 | Upload the same evidence twice | One stored object |
| A3-R4 | Investigation through Bedrock (A1.3 first) | Proposal, valid citations, MANUAL_REVIEW if invalid |
| A3-R5 | Approve; verify audit chain and S3 anchor | Chain valid; object locked |
| A3-R6 | SSE for over 60 s through ALB | No drop (idle timeout 300 s) |
| A3-R7 | Hit the model endpoint past its limit | 429 |
| A3-R8 | CloudWatch | JSON logs, retention 1 day, no secrets |

Rollback: `aws ecs update-service --desired-count 0`; set `GATEWAY_ENABLED=false` to fall back to direct; or `terraform destroy`.
Evidence: `reconcile-ai/docs/proof/aws-deploy-<date>.md`: task list, target health, locked object listing, golden path output, p50/p95, Cost Explorer number. Mask account ids and tokens.
Destroy: `terraform destroy` in the live root (the provider empties the anchor bucket with governance bypass; Part 8).

## 4.2 ai-gateway

What it needs:

| Item | Detail |
|---|---|
| Runtime | Distroless Java; 8080 API, 9464 management (health and metrics; never route 9464 through the ALB to the public) |
| Database | PG17 on the shared RDS; database `gateway` (extension `vector` from db-bootstrap; Flyway creates `invocation_ledger` at start) |
| Redis | One Fargate Redis task serves both: budget on DB 0 (`GATEWAY_REDIS_BUDGET_URL`), cache on DB 1 (`GATEWAY_REDIS_CACHE_URL`), password in the secret |
| Models | Bedrock via task role, `apac.amazon.nova-micro-v1:0` default |
| Task size | cpu 512 / memory 1024; desired 1 (set 2 by hand for A3-G5); health on 9464 `/actuator/health/readiness` |

Env var names: `GATEWAY_DB_URL`, `GATEWAY_DB_USER`, `GATEWAY_JWT_ISSUER`, `GATEWAY_JWT_JWK_SET_URI`, `GATEWAY_JWT_AUDIENCE`, `GATEWAY_ROUTING_MODELS`, `GATEWAY_BEDROCK_REGION`, `GATEWAY_REDIS_BUDGET_URL`, `GATEWAY_REDIS_CACHE_URL`, `GATEWAY_OUTBOX_RELAY_ENABLED` (false), `GATEWAY_CONSOLE_ORIGINS`, `GATEWAY_CONSOLE_OIDC_ISSUER`, `GATEWAY_CONSOLE_OIDC_CLIENT_ID` (`gateway-console`), `GATEWAY_BUDGET_DEFAULT_COST_CEILING_USD`, `GATEWAY_RATE_LIMIT_RPS`, `GATEWAY_RATE_LIMIT_BURST`. No provider key: Bedrock only.

Secrets: JSON secret `platform/gateway` (db password, `redis_budget_url`, `redis_cache_url`, cache and capture keys), values generated by Terraform.

Steps:

1. Build and push `ai-gateway` (`gateway-api/Dockerfile`, via `scripts/build-push-images.sh` with `GATEWAY_DIR`).
2. Same live root and plan/approve/apply as 4.1; no separate tfvars. Host `gateway.<DOMAIN>`.
3. No manual secrets: Terraform generates them (Secrets Manager values are in the state, bucket private and encrypted).
4. Database: after `db-bootstrap`, Flyway runs at start; verify the ledger table exists.
5. Smoke: ALB reaches 8080 only (9464 has no listener rule). Check readiness through the target group or the `live-status.sh` output, then make one governed call with a Keycloak token (aud `ai-gateway`).

Verification gate (A3-G):

| ID | Check | Pass |
|---|---|---|
| A3-G1 | Console and API behind ALB | Readiness UP; PKCE login works |
| A3-G2 | One governed call | One ledger row with model, tokens, cost |
| A3-G3 | Over-budget tenant | 429 |
| A3-G4 | Known attack prompt | Blocked and audited |
| A3-G5 | Two tasks | Limits shared through Redis |
| A3-G6 | Alarms | 4 OK; one forced alarm fires |

Rollback: desired count 0 (`scripts/live-down.sh`), or destroy.
Evidence: `docs/evidence/phase11/aws/` (ledger row, describe-services, target health, alarm states, Bedrock token counts).
Destroy: with the stack; then Part 8 checks.

## 4.3 EKA

What it needs:

| Item | Detail |
|---|---|
| Runtime | Three separate services: `eka-core` (Python, 8000, `EKA_COMPONENT=api`, reached by the edge over Cloud Map), `eka-edge` (Java, 8080, mgmt 8081, public host `eka.<DOMAIN>`), `eka-worker` (core image, `python -m eka.worker`, no port). The UI is inside the edge image (same origin) |
| Database | PG17 everywhere (resolved 2026-12-05) |
| Redis | Shared rate limit; edge fails open (Redis is the platform Redis task) |
| Files | S3 bucket via `EKA_STORAGE_BACKEND=s3` |
| Models | Bedrock via task role (apac Nova) until routed through the gateway |
| Identity | Keycloak issuer and JWKS (`EKA_EDGE_OIDC_JWK_SET_URI`); edge mints an internal ES256 token; core runs `EKA_AUTH_MODE=gateway` and reads the edge JWKS from `http://eka-edge.platform.internal:8081/actuator/jwks` (`EKA_GATEWAY_JWKS_URL`) |
| Task size | Core 1 vCPU / 2 GB; edge 0.5 / 1; worker 0.5 / 1 (separate tasks, not sidecars) |

Env var names: `EKA_ENVIRONMENT`, `EKA_AUTH_MODE`, `EKA_STORAGE_BACKEND`, `EKA_S3_BUCKET`, `EKA_S3_REGION`, `EKA_CHAT_PROVIDER`, `EKA_CHAT_MODEL`, `EKA_BEDROCK_REGION`, `EKA_EDGE_CORE_URL`, `EKA_EDGE_OIDC_ISSUER`, `EKA_EDGE_OIDC_JWK_SET_URI`, `EKA_EDGE_OIDC_AUDIENCE` (`eka-api`), `EKA_EDGE_UI_CLIENT_ID` (`eka-ui`), `EKA_EDGE_EPHEMERAL_KEY`, `EKA_GATEWAY_JWKS_URL`, `EKA_COMPONENT`, `FORWARDED_ALLOW_IPS`, `EKA_TEST_REAL_MODEL` (tests only).

Secrets: JSON secret `platform/eka` (`EKA_DATABASE_URL`, `EKA_EDGE_PSEUDONYM_SECRET`), generated by Terraform.

Steps:

1. Build and push `eka-core` and `eka-edge` (ARM64, via `scripts/build-push-images.sh` with `EKA_DIR`).
2. Same live root and plan/approve/apply as 4.1; no VPC ids to pass.
3. Run `db_bootstrap_run_task_command`, then migrations once: `eval "$(terraform output -raw eka_migrate_run_task_command)"` (one-off core task running `alembic upgrade head`, `assignPublicIp=ENABLED`). Then scale EKA up.
4. Ingest one small public document; run a hybrid search and a cited answer.

Verification gate (A3-E):

| ID | Check | Pass |
|---|---|---|
| A3-E1 | Migrate task, then api, worker, edge | Health UP |
| A3-E2 | Keycloak OIDC login; core rejects an external token | Both true |
| A3-E3 | Ingest; hybrid search; cited answer | Citations valid; verified mode works |
| A3-E4 | Tenant B queries tenant A data (RLS) | Nothing returned |
| A3-E5 | Fast mode streaming through ALB | Tokens stream |
| A3-E6 | WAF rule | Not deployed (WAF costs extra; rate limits and gateway budgets cover the demo). SKIP |

Rollback: desired count 0 for core, edge and worker, or destroy. If the migration is bad, destroy the stack and rerun.
Evidence: request log, isolation result, task list, Cost Explorer number.
Destroy: with the stack (`force_destroy` empties the files bucket).

## 4.4 ops-agent

What it needs:

| Item | Detail |
|---|---|
| Runtime | Java, port 8095; health `/actuator/health` |
| Database | One database on the shared RDS (run rows with heartbeat, append-only `tool_audit`) |
| Model | Gateway only. No provider key. `direct` mode is local-only |
| Identity | JWT resource server on the platform realm; roles `OPS_ALERT_SENDER`, `OPS_RUN_VIEWER` |
| Tools | Read-only: Prometheus (`OPSAGENT_PROMETHEUS_URL=http://prometheus.platform.internal:9090`, a Fargate task), logs (`OPSAGENT_LOG_DIR=/shared-logs/gateway`, the gateway ECS JSON file on EFS mounted read-only), runbook (`OPSAGENT_RUNBOOK=/app/runbook/RUNBOOK.md`, baked into the image), health. No Loki and no CloudWatch tool |
| Mail | Optional: SES SMTP only when `ops_agent_smtp_host` is set (`OPSAGENT_SMTP_HOST`, `OPSAGENT_SMTP_PORT`); sandbox needs sender and recipient verified; whether SES mail works is verified on deploy day (tracker Phase A) |
| Task size | cpu 512 / memory 1024, ARM64, desired 1; public host `agent.<DOMAIN>`, health `/actuator/health/liveness` |

Env var names: `OPSAGENT_PORT`, `OPSAGENT_MODEL_MODE` (gateway), `OPSAGENT_GATEWAY_URL`, `OPSAGENT_GATEWAY_TOKEN_URI`, `OPSAGENT_GATEWAY_READINESS`, `OPSAGENT_JWT_ISSUER`, `OPSAGENT_JWT_AUDIENCE`, `OPSAGENT_JWT_JWK_SET_URI`, `OPSAGENT_PROMETHEUS_URL`, `OPSAGENT_RUNBOOK`, `OPSAGENT_SMTP_HOST`, `OPSAGENT_SMTP_PORT`, `OPSAGENT_LOG_DIR`, `OPSAGENT_DB_URL`, `OPSAGENT_DB_USER`, `OPSAGENT_LEGACY_WEBHOOK_ENABLED` (`true` on AWS: Alertmanager authenticates with a bearer token, `OPSAGENT_WEBHOOK_TOKEN`), `OPSAGENT_LEGACY_TENANT`.

Secrets: JSON secret `platform/ops-agent` (`OPSAGENT_DB_PASSWORD`, `OPSAGENT_GATEWAY_CLIENT_SECRET`, `OPSAGENT_WEBHOOK_TOKEN`); Alertmanager holds the same webhook token in `platform/alertmanager`. No SMTP password is wired in Terraform; do not create long-term IAM keys for SES.

Steps:

1. Build and push the cloud image (`ops-agent-cloud/Dockerfile`: ops-agent plus the ai-gateway `RUNBOOK.md`) via `scripts/build-push-images.sh` with `OPS_AGENT_DIR`.
2. Same live root; the service, Prometheus and Alertmanager come with it.
3. Optional SES: verify one sender and one recipient identity in Sydney (sandbox), `aws ses list-identities`, and set `ops_agent_smtp_host`.
4. Database `opsagent` and role come from `db-bootstrap`; Flyway runs at start.
5. Force an alert: `POST /alerts` (Alertmanager v4 payload) with `Authorization: Bearer <webhook token>`, as Alertmanager does, or trigger a real rule from `observability/cloud/prometheus/rules/`.

Verification gate (A3-O):

| ID | Check | Pass |
|---|---|---|
| A3-O1 | 8095 is reachable only through the ALB host rule `agent.<DOMAIN>` (JWT or bearer protected) and from inside the tasks SG | Direct requests to the task IP time out |
| A3-O2 | Forced alert | One run row, tool audit rows, one mail |
| A3-O3 | Tool outside the allow-list | 403 recorded |
| A3-O4 | Inspect the task definition | No provider key; only the gateway client secret |

Rollback: desired count 0; disable the alert route.
Evidence: run id, `tool_audit` rows, mail screenshot with addresses masked.
Destroy: with the stack.

## 4.5 Keycloak and platform

What it needs:

| Item | Detail |
|---|---|
| Image | Thin image `keycloak/Dockerfile.cloud` (Keycloak 26.3, optimized build, `KC_CACHE=local`) that bakes `realm-platform.cloud.json`; starts with `start --optimized --import-realm` (import on first start only) |
| Database | Database and role `keycloak` on the shared RDS (`KC_DB=postgres`, `KC_DB_URL`, `KC_DB_USERNAME`, `KC_DB_PASSWORD`) |
| Hostname | Host rule `auth.<DOMAIN>`; `KC_HOSTNAME=https://auth.<DOMAIN>`, `KC_PROXY_HEADERS=xforwarded`, `KC_HTTP_ENABLED=true` (TLS ends at the ALB); health `:9000/health/ready` (management port, not routed) |
| Task size | 0.5 vCPU / 1 GB as deployed (the optimized build keeps start-up short); if start-up is slow or OOM, raise to 1 / 2; actual start time verified on deploy day (tracker Phase A) |
| Admin | Bootstrap admin from `KC_BOOTSTRAP_ADMIN_USERNAME` / `KC_BOOTSTRAP_ADMIN_PASSWORD` (secret); `/admin` and `/realms/master` blocked at the ALB; open temporarily with `keycloak_admin_allowed_cidrs = ["<your IP>/32"]` to set demo passwords |

Secrets: JSON secret `platform/keycloak` (`KC_BOOTSTRAP_ADMIN_PASSWORD`, `KC_DB_PASSWORD`, `KC_SVC_TENANT_A_SECRET`, `KC_SVC_TENANT_B_SECRET`, `KC_OPS_AGENT_GATEWAY_SECRET`). The realm JSON holds `${KC_*}` placeholders that Keycloak resolves from the task environment at import.

Steps:

1. The realm is `keycloak/realm-platform.cloud.json`, already baked into the image (placeholders resolved from the task env at import). Redirect URIs are the `attestlab.pro` hosts (6.4a).
2. Deploy with the live root (`live-up.sh` starts Redis and Keycloak first). Realm import happens on the first start; demo users have no password until you set them.
3. Check the issuer: `curl https://auth.<DOMAIN>/realms/platform/.well-known/openid-configuration`. The `issuer` must exactly match every service's issuer variable. Until `acm_dns_validated = true` there is no HTTPS listener, so the check waits for the certificate step.

Verification gate (A4.2): a token for every client has the expected `aud`, `tenant_id`, `azp`; JWKS is reachable from each service SG.

Rollback: desired count 0 and redeploy the previous task definition. Evidence: decoded claims with secrets removed. Destroy: with the stack.

---

# Part 5. Integrated deployment

Maps to tracker Phase A4. Order follows the dependencies. If any gate fails, stop spending, apply the rollback, fix offline, retry.

## 5.1 Runbook phases

| Phase | Steps | Verification gate | Rollback | Evidence | Tracker |
|---|---|---|---|---|---|
| 0. Prerequisites | Part 1 gate L green; Part 2 done; images built with the same sha; owner approves the cap | Budgets exist; Nova quota non-zero; plan reviewed | Nothing created | Plan output | A0 |
| 1. Network and data | VPC, public subnets, S3 endpoint, SGs, RDS, Redis task, S3 buckets, generated secrets, log groups; then run the `db-bootstrap` task (one database and role per service, `vector` extension) | DB not public; SG matrix matches 5.2; `aws ec2 describe-nat-gateways` empty | `terraform destroy` this root | Resource list, SG rules | A4.1 |
| 2. Identity | Keycloak up, realm imported, secrets set | Every client token has the right `aud`, `tenant_id` | Count 0; previous task definition | Decoded claims | A4.2 |
| 3. Gateway | Deploy ai-gateway, route to Nova | Readiness UP; one governed call writes a ledger row; budget denial 429 | Count 0 | describe-services; ledger row | A4.3, A3-G |
| 4. EKA | `eka_migrate_run_task_command`, then core, worker, edge; ingest a small public doc | Isolation holds; cited answer | Count 0 | Request log | A3-E |
| 5. reconcile-ai | Deploy (Flyway at start) with `GATEWAY_*` and `EKA_BASE_URL`; run the golden path against live URLs | Golden path RESOLVED; audit chain valid; anchor locked; EKA down gives fail-closed; cross-tenant 404 | `GATEWAY_ENABLED=false`; count 0 | Output vs local L8 | A4.3 to A4.7 |
| 6. ops-agent + Alertmanager | Deploy ops-agent, Prometheus and Alertmanager tasks; optional SES identities; force an alert | One run row, tool audit rows, one mail | Count 0; disable route | Run id; masked mail | A4.5 |
| 7. Evidence and cost | Ledger plus Cost Explorer per golden path run; write proof note and register rows | All gates recorded; spend within batch cap | none | Proof note | A4.8 |
| 8. Destroy | Part 8 runbook | Stray-resource checks empty | none | Empty state list; next-day Cost Explorer flat | A4.9 |

Per-run budget: one 4-hour integrated session costs about USD 1.4 (Part 7). Do not leave it running overnight.

## 5.2 Security group matrix

Rules are by security group id, not CIDR, except the ALB.

| From | To | Port | Purpose |
|---|---|---|---|
| Internet | ALB SG | 80 (redirect), 443 | Only public entry |
| ALB SG | reconcile, EKA edge, gateway, Keycloak SGs | 8080 | Targets |
| reconcile SG | gateway SG, EKA edge SG, Keycloak SG | 8080 | Chat, knowledge, token and JWKS |
| gateway, EKA, ops-agent SGs | Keycloak SG | 8080 | JWKS and token |
| ops-agent SG | gateway SG | 8080, 9464 | Chat and readiness |
| Alertmanager SG | ops-agent SG | 8095 | The only ingress to ops-agent |
| Service SGs | RDS SG | 5432 | Each service, own database |
| gateway, EKA, reconcile SGs | Redis SG | 6379 | Budget, cache, limits |
| Services | Internet (egress) | 443 | Image pull, Bedrock, SES, S3 (public IP, no NAT) |
| Everything else | - | - | Denied |

Egress stays open on 443 because there is no NAT or endpoint. Mitigations: tasks accept no inbound from the internet except through the ALB, and ops-agent has no provider key. Bedrock and SES interface endpoints would restrict egress but cost 0.01/hr per AZ each, so they are skipped (decision for the owner).

Also: 9464 (gateway management) and the Keycloak admin console have no public ALB rule. As deployed (`live/security.tf`), all ten services share one tasks SG, so the per-service rows above are enforced by application auth and the listener rules, not by separate SGs; RDS and EFS accept only the tasks SG.

## 5.3 Routing

Host rules only, one host per service under the wildcard certificate: `reconcile.`, `eka.`, `gateway.`, `auth.`, `agent.` plus the apex landing page (see 6.4a). No path prefixes, so no app needs a base path. Service-to-service calls use Cloud Map names under `platform.internal` (for example `http://gateway.platform.internal:8080`).

---

# Part 6. Live showcase for hiring managers

Maps to tracker Phase A5.

## 6.1 Honest cost note

Updated 2026-12-05 from the Terraform sizing (estimates, not billed). Running all 10 services costs about USD 0.33 to 0.35 per hour, so a 4-hour session is about USD 1.4. After `live-down.sh` the idle floor is about USD 0.045 per hour (about USD 33 per month, mostly the ALB and 2 public IPv4 addresses). Destroy the stack if it will be idle for more than about 2 days. Bedrock and OpenAI tokens and log ingestion are extra (cents). Always-on (about USD 250 per month) exceeds the credits, so do not leave it running.

The demo window is MANUAL: `scripts/live-up.sh` and `scripts/live-down.sh`. No scheduler (EventBridge) is deployed.

## 6.2 Options (all numbers are ESTIMATES to verify)

| Option | How it works | Approx. cost | Pros | Cons |
|---|---|---|---|---|
| (a) On-demand windows (chosen) | `live-up.sh` / `live-down.sh` scale ECS desired counts and start/stop RDS by hand. ALB stays (about 0.0225/hr plus IPv4) | Per 40 h/month window: about 12 to 16 compute plus ALB always-on about 17 plus RDS storage. About 35 to 50 per month (estimate; the real bill is verified on deploy day, tracker Phase A) | Real AWS, real stack | RDS auto-restarts after 7 days stopped; cold start 3 to 6 min; links are dead outside windows |
| (b) Lean always-on single EC2 | One t4g.large (estimate about 0.07 to 0.08/hr) running docker compose behind Caddy with Let's Encrypt TLS; Postgres in a container | About 55 to 70 per month plus public IPv4 about 3.7 (0.005/hr) plus EBS (estimate) | Always up, simple, HTTPS | Not the ECS/RDS story; weaker evidence of managed services; 8 GB RAM tight for everything; single point of failure; Elastic IP IPv4 charge applies |
| (c) Recorded demo plus deploy on request | Video and screenshots in README; you deploy for an interview call with 24 h notice | About 0 idle; about 1.5 per session | Cheapest; safest | Viewer cannot click |

Recommendation: (a) for planned windows (for example when you are applying and around interviews), or (b) if you want a permanent link; (c) always, in the README.

Budget logic: whichever option you pick, set a hard monthly ceiling in the budget (USD 20 alert already exists) and review weekly (A5.5).

## 6.3 Abuse protection

| Control | Setting |
|---|---|
| Demo users | One Keycloak demo user per tenant, read and try only; no admin roles |
| Model budget | Gateway per-tenant daily budget, for example USD 0.20 per day; over budget gives 429 |
| Rate limits | Per-user limits on model endpoints (reconcile-ai and gateway already have them; A3-R7) |
| WAF | Not deployed (about USD 5 per month plus rule fees, skipped in `live/alb.tf`); gateway limits (`GATEWAY_RATE_LIMIT_RPS=2`, burst 5) and the USD 0.20 ceiling come first |
| Input | No free-text admin; no file upload larger than the small demo limit; guardrails on |
| Data | No scheduled reset is deployed; destroy and re-apply wipes all data |
| Secrets | None in README; demo passwords are set at deploy and rotated each window |
| Kill switch | A one-command script that sets all desired counts to 0 |

## 6.4 Domain and TLS (owner decision)

| Choice | Result |
|---|---|
| ALB DNS name over HTTP | Works with no setup; browsers show "Not secure"; not good for a login page |
| Own domain plus ACM certificate on the ALB | HTTPS, clean links. The domain `attestlab.pro` is registered at Porkbun (external DNS, Route 53 not used), so it is a real cost outside the credits |
| Free subdomain from a DNS provider | Free; point a CNAME to the ALB; ACM DNS validation works with any DNS host |
| Option (b) Caddy | Let's Encrypt works with any domain or subdomain you control |

Keycloak and the console PKCE login really want HTTPS. If you stay on HTTP, treat the showcase as a demo only and keep it behind demo accounts with no real data. Decision: HTTPS on `attestlab.pro` with one ACM wildcard certificate; until `acm_dns_validated = true` only HTTP exists.

## 6.4a attestlab.pro subdomains, issuer and clients

Domain: `attestlab.pro` (registered at Porkbun). One ALB, host-based routing, one ACM wildcard certificate.

| Host | Serves | Notes |
|---|---|---|
| `attestlab.pro` (apex) | Landing page (ALB fixed response, `landing/index.html`, at most 1024 bytes) | Porkbun ALIAS/ANAME to the ALB |
| `reconcile.attestlab.pro` | ReconcileAI UI and API | Client `reconcile-ui`, audience `reconcile-api` |
| `eka.attestlab.pro` | Enterprise Knowledge Assistant UI and edge | Client `eka-ui`, audience `eka-api` |
| `gateway.attestlab.pro` | AI Gateway operator console | Client `gateway-console`, audience `ai-gateway` |
| `agent.attestlab.pro` | Ops incident-triage agent (API only) | Audience `ops-agent` (service clients) |
| `auth.attestlab.pro` | Keycloak | Issuer `https://auth.attestlab.pro/realms/platform` |

Issuer for every service: `https://auth.attestlab.pro/realms/platform` (must equal the token `iss`; Keycloak runs with `KC_HOSTNAME=https://auth.attestlab.pro` behind the ALB with `KC_PROXY_HEADERS=xforwarded`).

Browser clients (public, authorization code with PKCE S256, no secret, direct grants off), all in realm `platform` (`keycloak/realm-platform.cloud.json`):

| Client | Redirect URI | Audience | Claims |
|---|---|---|---|
| `reconcile-ui` | `https://reconcile.attestlab.pro/auth/callback` | `reconcile-api` | `tenant_id`, `roles` (RECON_ANALYST, APPROVER_L1, APPROVER_L2, SRE_ADMIN) |
| `eka-ui` | `https://eka.attestlab.pro/callback` | `eka-api` | `roles` (`eka-admin` makes an admin; not given to demo users) |
| `gateway-console` | `https://gateway.attestlab.pro/*` | `ai-gateway` | `tenant_id`, `roles` |

Demo users (four, two per tenant): `demo-analyst-*` hold RECON_ANALYST + SECURITY_AUDITOR, `demo-viewer-*` hold OPS_RUN_VIEWER + APPROVER_L1; all carry `tenant_id`; passwords are set at deploy through the admin console, never committed. Service-account clients keep their audiences: `svc-reconcile-*` (optional `aud-eka-api`, `aud-ai-gateway`), `ops-agent-gateway` (`ai-gateway`), `ops-alertmanager-*` and `ops-viewer-*` (`ops-agent`).

Steps:

Steps (Terraform creates the certificate, listeners and host rules; the owner only edits DNS at Porkbun):

1. `terraform output acm_validation_records`: add the validation CNAME (host without the domain; Porkbun appends it). Wait until the certificate is ISSUED.
2. `terraform output porkbun_dns_records`: CNAME `reconcile`, `eka`, `gateway`, `agent`, `auth` to the ALB DNS name; ALIAS (or ANAME) on the apex, because a CNAME is not allowed there.
3. Set `acm_dns_validated = true`, plan, apply: HTTPS listener, host rules move to it, HTTP redirects.
4. Check: `curl -s https://auth.attestlab.pro/realms/platform/.well-known/openid-configuration` returns 200 and the `issuer` equals the value above.

Do not share the links publicly before the owner has reviewed the abuse controls in 6.3.

## 6.5 README "Live demo" template

```
## Live demo

Status: <ONLINE | OFFLINE (runs on scheduled windows)>
Windows: <days and hours with time zone>
URL: <https://app.<DOMAIN> or ALB DNS>
Demo login: tenant A user "<demo-user-a>" / password in the pinned note <where>  (read and try only)
What to try: 1) open a break 2) run AI investigation 3) see cited evidence 4) approval stays human
Limits: <USD per day model budget>, <requests per minute>; data resets nightly
Cost note: runs on AWS credits; if offline, watch the video: <VIDEO_LINK>
Architecture: <link to diagram> | Evidence: <link to proof note>
Request a live session: <contact method that is not an e-mail in the repo>
```

LinkedIn usage: put the README "Live demo" anchor link (not the raw ALB URL, which changes on every redeploy) in the post and Featured section. State the windows in the post. Use a stable name (domain or redirect) so old links keep working.

## 6.6 Sunset

The Free Plan ends after 184 days or when credits run out. Two weeks before the date from A0.7: either destroy everything and switch to option (c), or upgrade (a decision about leaving the Free Plan, which is irreversible and removes the spend cap, so decide with the budget in hand). Record the decision (A5.6).

---

# Part 7. Cost

All prices are ap-southeast-2 estimates to verify in the Pricing Calculator before use.

| Item | Estimate |
|---|---|
| ALB | 0.0225/hr plus 0.008 per LCU-hr |
| Public IPv4 | 0.005/hr each (each Fargate task with a public IP, ALB nodes, EC2 EIP) |
| Interface VPC endpoint | 0.01/hr per AZ (not used) |
| Fargate x86 | 0.04656 per vCPU-hr, 0.00511 per GB-hr |
| Fargate ARM64 | 0.03732 per vCPU-hr, 0.00409 per GB-hr |
| RDS db.t4g.micro | about 0.016/hr plus storage |
| Secrets Manager | 0.40 per secret per month |
| CloudWatch Logs | 0.76 per GB after 5 GB free |
| Nova Micro | 0.000035 per 1K input tokens, 0.00014 per 1K output tokens |

Worked example: a 0.5 vCPU / 1 GB ARM task is 0.5 x 0.03732 + 1 x 0.00409 = about 0.0228/hr, plus 0.005 for its public IP, about 0.028/hr. Ten tasks (six at 0.5/1, EKA core 1/2, three at 0.25/0.5) plus ALB and RDS give the integrated range.

| Scenario | Estimate |
|---|---|
| Integrated stack | about USD 0.33 to 0.35 per hour (`infra/terraform/README.md`) |
| One 4-hour run | about USD 1.4 |
| Always-on (a month, about 730 h) | about USD 250: too much |
| Single-project test (2 h) | about USD 0.2 to 0.5 |
| Bedrock smoke phase (A1) | under USD 0.50 total |

Budget plan for about USD 200 credits (planning only):

| Bucket | USD |
|---|---|
| Phase A1 and A2 (Bedrock smoke, managed data) | 3 |
| Phase A3 single-project tests (4 projects, 2 runs each) | 8 |
| Phase A4 integrated rehearsals (4 runs) | 8 |
| Live showcase windows (manual, about 4 months) | 120 to 160 |
| Reserve for mistakes and stray resources | 20 |
| Unspent buffer | rest |

Weekly review: Cost Explorer by service and by tag `project`; Billing credits page; Budgets alerts. A 50 percent alert at USD 2.50 of the USD 5 budget in a week with no deployment means a stray resource: run Part 8.

---

# Part 8. Destroy runbook and stray-resource checklist

## 8.1 Destroy order

1. Stop load. Capture final evidence and cost to date.
2. Optionally scale to zero first: `scripts/live-down.sh` (all services to 0, RDS stopped).
3. `terraform destroy` empties both buckets itself (`force_destroy`, governance bypass; the owner session needs `s3:BypassGovernanceRetention`). Only if that fails, empty the anchor bucket by hand, including all versions and delete markers:
   ```
   aws s3api list-object-versions --bucket <ANCHOR_BUCKET> --query '{Objects: Versions[].{Key:Key,VersionId:VersionId}}' --output json > /tmp/v.json
   aws s3api delete-objects --bucket <ANCHOR_BUCKET> --bypass-governance-retention --delete file:///tmp/v.json
   ```
   Repeat for `DeleteMarkers`, and empty the EKA files bucket the same way.
4. `cd infra/terraform/live && terraform plan -destroy -out=destroy.tfplan`, owner reads it, `terraform apply destroy.tfplan`. One root, so no per-service order. Keep the state bucket (`bootstrap`) until the whole project is over.
5. Run the checks below; every list must be empty (the state bucket remains by design).
6. Next day and two days later, check Cost Explorer; write the figure in the proof note.
7. Rotate any provider key that was ever pasted into a secret. Let the 12-hour session expire.

## 8.2 Stray-resource checks

Run with `--profile portfolio --region ap-southeast-2`.

```
# ECS
aws ecs list-clusters
aws ecs list-services --cluster <C>
aws ecs list-tasks --cluster <C>
# Load balancers and target groups
aws elbv2 describe-load-balancers --query 'LoadBalancers[].LoadBalancerArn'
aws elbv2 describe-target-groups --query 'TargetGroups[].TargetGroupArn'
# RDS and snapshots
aws rds describe-db-instances --query 'DBInstances[].DBInstanceIdentifier'
aws rds describe-db-snapshots --query 'DBSnapshots[].DBSnapshotIdentifier'
aws rds describe-db-instance-automated-backups --query 'DBInstanceAutomatedBackups[].DBInstanceIdentifier'
# EFS and Cloud Map
aws efs describe-file-systems --query 'FileSystems[].FileSystemId'
aws servicediscovery list-namespaces
# Network
aws ec2 describe-nat-gateways --filter Name=state,Values=available,pending
aws ec2 describe-addresses --query 'Addresses[].PublicIp'
aws ec2 describe-network-interfaces --query 'NetworkInterfaces[].{id:NetworkInterfaceId,desc:Description}'
aws ec2 describe-vpc-endpoints --query 'VpcEndpoints[].VpcEndpointId'
aws ec2 describe-instances --filters Name=instance-state-name,Values=running,stopped --query 'Reservations[].Instances[].InstanceId'
aws ec2 describe-volumes --query 'Volumes[].VolumeId'
# Logs
aws logs describe-log-groups --query 'logGroups[].{n:logGroupName,r:retentionInDays}'
# ECR
aws ecr describe-repositories --query 'repositories[].repositoryName'
# Secrets (also those scheduled for deletion)
aws secretsmanager list-secrets --include-planned-deletion --query 'SecretList[].{n:Name,d:DeletedDate}'
# S3 (state bucket stays)
aws s3api list-buckets --query 'Buckets[].Name'
# Others
aws ses list-identities
aws cloudwatch describe-alarms --query 'MetricAlarms[].AlarmName'
aws sns list-topics
```

Notes: leftover ENIs often belong to a deleted ALB or task and vanish in a few minutes; a secret in planned deletion with a recovery window blocks re-creating the same name (hence `recovery_window_in_days = 0`); RDS stopped instances restart themselves after 7 days; Budgets stay by design.

Gate: every list is empty except the state bucket and permanent items you chose to keep. Evidence: paste the (masked) empty outputs in the proof note (A4.9).

---

# Part 9. Approval gates and AI assistant limits

| Gate | Owner decision | When |
|---|---|---|
| G1 | Account secured (root MFA, budgets, anomaly monitor) | Before any AWS work |
| G2 | Approve the cap and models for this batch | Before every batch |
| G3 | Approve `terraform apply` after reading the plan summary | Before each apply |
| G4 | Approve any paid API use (Bedrock, OpenAI) | Before each live run |
| G5 | Confirm destroy and the stray-resource check | End of each batch |
| G6 | Approve any showcase window, schedule or budget raise | Before Part 6 changes |

What the AI assistant will do: write and update documentation, runbooks and tests; run offline checks (`terraform fmt`, `validate`, offline plan without credentials, local Docker, LocalStack); prepare exact commands; propose evidence rows.

What it will not do: run `terraform apply` or `destroy`, call Bedrock or any paid API, or run any command that needs live AWS credentials without your explicit OK for that step; print or store secrets, tokens, account ids, e-mails or handles; create access keys; leave a stack running.

Git and GitHub are read-only for the assistant: no add, commit, push, stash, checkout, merge, rebase, reset or tag, and no GitHub changes. It gives you the commands; you commit and push yourself.

---

# Appendix A. Command cheat sheet

| Task | Command |
|---|---|
| Login | `aws login --profile portfolio` |
| Who am I | `aws sts get-caller-identity --profile portfolio` |
| Env for old SDKs | `eval "$(aws configure export-credentials --profile portfolio --format env)"` |
| List Nova models | `aws bedrock list-foundation-models --by-provider amazon --region ap-southeast-2` |
| List profiles | `aws bedrock list-inference-profiles --region ap-southeast-2` |
| One Converse call | `aws bedrock-runtime converse --model-id apac.amazon.nova-micro-v1:0 --messages '[{"role":"user","content":[{"text":"Say OK"}]}]'` |
| ECR login | `aws ecr get-login-password \| docker login --username AWS --password-stdin <REGISTRY>` |
| Build ARM64 | `docker buildx build --platform linux/arm64 -t <REG>/<SVC>:<SHA> --push .` |
| Plan, approve, apply | `terraform plan -out=tfplan` then (after OK) `terraform apply tfplan` |
| Force deploy | `aws ecs update-service --cluster <C> --service <S> --force-new-deployment` |
| Scale off / on | `aws ecs update-service --cluster <C> --service <S> --desired-count 0` (or N) |
| Session up / down | `scripts/live-up.sh` / `scripts/live-down.sh` (also `live-status.sh`) |
| Stop / start RDS | `aws rds stop-db-instance --db-instance-identifier <ID>` / `start-db-instance` |
| Tail logs | `aws logs tail /ecs/<SVC> --since 10m --follow` |
| Put secret | `aws secretsmanager put-secret-value --secret-id <NAME> --secret-string "$VALUE"` |
| Target health | `aws elbv2 describe-target-health --target-group-arn <ARN>` |
| Run one-off task | `aws ecs run-task --cluster <C> --task-definition <TD> --launch-type FARGATE --network-configuration "awsvpcConfiguration={subnets=[<S>],securityGroups=[<SG>],assignPublicIp=ENABLED}"` |
| Cost today | Console Cost Explorer (grouped by service); CLI `aws ce get-cost-and-usage` costs per call, so prefer the console |

# Appendix B. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| AccessDenied "no service control policy allows ..." | SCP block: wrong region, NAT gateway, blocked service | Use `ap-southeast-2`; remove NAT; remove the blocked resource |
| `ThrottlingException` on Bedrock at the first call | Quota is 0 on a new account | Service Quotas, search "Nova", request an increase (A0.6) |
| AccessDenied on Bedrock only sometimes | IAM misses one of the six APAC foundation-model ARNs | Use the Part 2.9 policy in full |
| `ExpiredToken` or `Unable to locate credentials` | 12-hour login ended | `aws login --profile portfolio` |
| `CannotPullContainerError` | Task has no public IP or no route to the internet gateway; or wrong image architecture or tag | `assignPublicIp=ENABLED`, public subnet route to IGW, ARM64 image, tag exists in ECR |
| Task exits with `exec format error` | amd64 image on an ARM64 task | Rebuild with `--platform linux/arm64` |
| Target group unhealthy | Wrong health path or port; SG blocks ALB; app slow to start | Fix path (readiness), allow ALB SG, raise health check grace period |
| SSE drops after 60 s | ALB idle timeout default | Set `idle_timeout = 300`; send heartbeats |
| 401 on every call | Issuer mismatch between token and service | Set Keycloak hostname first; match issuer strings exactly |
| `terraform destroy` fails on bucket | Object Lock versions remain | Empty with governance bypass (Part 8) |
| Secret name already exists | Previous secret in recovery window | `recovery_window_in_days = 0`, or `aws secretsmanager delete-secret --force-delete-without-recovery` |
| Spend higher than expected | Stray ALB, public IPv4, ENIs, RDS restarted after 7 days stopped | Part 8 checks |
| `terraform init` lock error | Stale lock file in S3 | Check no other apply runs; remove the `.tflock` object only if sure |
| Keycloak OOM or slow start | Task too small | Raise to 1 vCPU / 2 GB |
