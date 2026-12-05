# Platform AWS Terraform (shared root)

One stack for the whole platform on AWS (ap-southeast-2 only): reconcile-ai, ai-gateway, EKA (edge, core, worker),
ops-agent, Keycloak, Redis, Prometheus and Alertmanager on ECS Fargate (ARM64) behind one ALB, with one RDS
PostgreSQL 17 instance. Account facts and decisions come from `docs/deployment/AWS_FEATURE_TESTING_TRACKER.md`
section 0 and `END_TO_END_DEPLOYMENT_GUIDE.md`.

**Status: written and statically checked only. Nothing here has been planned or applied against AWS.** Every
`plan`/`apply`/`destroy` is an owner action, after reading the plan (guide Part 9, gates G2 to G5).

```
infra/terraform/
  bootstrap/          D5  S3 state bucket (local state, apply once, keep)
  live/               D1-D4  the stack (S3 backend, native lock file)
    sql/bootstrap.sql     per-service roles, databases, pgvector (run by the db-bootstrap task)
    tests/                terraform test, AWS provider mocked
  modules/service/    one Fargate service: task def, service, target group + host rule, Cloud Map, logs, IAM
  scripts/            live-up.sh, live-down.sh, live-status.sh, build-push-images.sh
../../keycloak/Dockerfile.cloud          Keycloak with the cloud realm baked in
../../observability/cloud/prometheus/    Prometheus image (Cloud Map dns_sd, ai-gateway rules staged at build)
../../observability/cloud/alertmanager/  Alertmanager image (one route: ops-agent webhook)
../../ops-agent-cloud/Dockerfile         ops-agent + ai-gateway RUNBOOK.md baked in
```

## What gets created

| Area | Resources | Notes |
|---|---|---|
| Network | 1 VPC, 2 public subnets (2 AZs), IGW, S3 gateway endpoint | **No NAT** (Free Plan SCP), no interface endpoints. Tasks use `assign_public_ip`. |
| Security groups | ALB (80/443 from the world), tasks (from ALB on 8080/8081/8095/9000/9464 + listed service ports from itself), RDS (5432 from tasks), EFS (2049 from tasks) | Health ports 8081/9000/9464 have no listener rule, so they are not public. |
| ALB | idle timeout 300 s, HTTP to HTTPS redirect, ACM cert for `attestlab.pro` + `*.attestlab.pro` | Host rules: `reconcile.`, `eka.`, `gateway.`, `auth.`, `agent.`. Apex/unknown host: landing page from `platform/landing/index.html` (at most 1024 chars). `/actuator/prometheus` and Keycloak `/admin`, `/realms/master` are blocked. |
| ECR | reconcile-ai, ai-gateway, eka-core, eka-edge, ops-agent, keycloak, prometheus, alertmanager | Immutable tags, scan on push, keep last 5, `force_delete`. usage-aggregator is not deployed (Kafka-only consumer; Kafka stays off). |
| RDS | PostgreSQL 17, db.t4g.micro, gp3 20 GB, single-AZ, private, `rds.force_ssl=1` | Master password managed by RDS in Secrets Manager. Destroyable: no final snapshot, no deletion protection, backups 1 day and deleted with the instance. |
| Secrets | 8 JSON secrets (one per service + OpenAI key) | `recovery_window_in_days = 0`. Values from `random_password`/`tls_private_key`; never in code or outputs, **but they are in the state** (bucket is private, encrypted, TLS-only). |
| ECS | cluster (Fargate), Cloud Map `platform.internal`, 10 services, db-bootstrap task definition | All ARM64. Logs: awslogs, 1-day retention. |
| Storage | S3 anchor bucket (Object Lock GOVERNANCE 1 day), S3 EKA files bucket, EFS (shared gateway log file for ops-agent) | All `force_destroy`. |
| Budgets | USD 5 and USD 20 monthly | Alerts 50/80/100% actual and 100% forecast to `budget_alert_emails` (tfvars only). |

### Services

| Service | Size | Public host | Health check | Cloud Map |
|---|---|---|---|---|
| reconcile (reconcile-ai) | 0.5 vCPU / 1 GB | reconcile. | `:8080/actuator/health/readiness` | `reconcile.platform.internal:8080` |
| gateway (ai-gateway) | 0.5 / 1 | gateway. | `:9464/actuator/health/readiness` | `gateway…:8080`, mgmt `:9464` |
| eka-edge | 0.5 / 1 | eka. (everything, UI is same-origin) | `:8081/actuator/health/readiness` | `eka-edge…:8080`, mgmt `:8081` |
| eka-core | 1 / 2 | none | container: `/health/live` | `eka-core…:8000` |
| eka-worker | 0.5 / 1 | none | none | none used |
| keycloak | 0.5 / 1 | auth. | `:9000/health/ready` | `keycloak…:8080` |
| ops-agent | 0.5 / 1 | agent. | `:8095/actuator/health` | `ops-agent…:8095` |
| redis | 0.25 / 0.5 | none | container: `redis-cli ping` | `redis…:6379` (password) |
| prometheus | 0.25 / 0.5 | none | none | `prometheus…:9090` |
| alertmanager | 0.25 / 0.5 | none | none | `alertmanager…:9093` |

Identity: every service validates issuer `https://auth.attestlab.pro/realms/platform` (Keycloak `KC_HOSTNAME` is that
URL, so tokens carry it even when fetched internally). JWKS and token endpoints are called over
`http://keycloak.platform.internal:8080`; only reconcile-ai's `OIDC_ISSUER_URI` discovery goes through the public URL.

Models: only ai-gateway (and EKA core, until EKA routes through the gateway) holds Bedrock rights:
`bedrock:InvokeModel` + `InvokeModelWithResponseStream` on the `apac.amazon.nova-micro/lite-v1:0` inference profiles in
Sydney plus the foundation models in all six APAC regions they route to. reconcile-ai uses the gateway
(`reconcile_chat_route = "gateway"`, profile `mock-llm`); set `"bedrock"` to give it its own rights instead.

Observability: Prometheus scrapes reconcile, gateway (job `gateway`, as the ai-gateway rules expect), eka-edge,
Keycloak and Alertmanager; alerts go to Alertmanager, then to ops-agent `POST /alerts` with a bearer token. Logs:
stdout to CloudWatch (1 day); ai-gateway also writes an ECS JSON file to EFS, which ops-agent's `searchLogs` reads
read-only. There is no Loki: ops-agent has no Loki client.

## Order of operations

Prerequisites: AWS CLI v2.32+, Terraform 1.10+, Docker buildx, `aws login --profile portfolio`, Bedrock Nova quota
not 0 (tracker A0.6), budgets owner-approved. Everything below runs from `platform/infra/terraform`.

1. **Bootstrap (once).**
   ```
   cd bootstrap
   cp terraform.tfvars.example terraform.tfvars        # set aws_account_id (git-ignored)
   terraform init
   terraform plan -out=tfplan                          # STOP: owner reads it (4 S3 resources + policy)
   terraform apply tfplan
   terraform output -raw backend_hcl > ../live/backend.hcl
   ```
2. **Backend.** `cd ../live && terraform init -backend-config=backend.hcl`
3. **Live stack, services at 0.** `cp terraform.tfvars.example terraform.tfvars` and set `aws_account_id`,
   `budget_alert_emails`, `acm_dns_validated = false`, `initial_desired_count = 0`.
   `terraform plan -out=tfplan`, STOP for approval (check: no `aws_nat_gateway`, region ap-southeast-2),
   `terraform apply tfplan` (about 15 minutes; RDS is the slow part).
4. **OpenAI key (paid API, owner OK).** reconcile-ai's embeddings are locked to OpenAI:
   `aws secretsmanager put-secret-value --profile portfolio --region ap-southeast-2 --secret-id platform/reconcile-openai --secret-string "$OPENAI_API_KEY"`
5. **Push images.** Set `RECONCILE_AI_DIR`, `GATEWAY_DIR`, `EKA_DIR`, `OPS_AGENT_DIR`, then
   `TAG=$(git rev-parse --short HEAD) scripts/build-push-images.sh`. Set `default_image_tag` to that tag, plan, apply.
6. **DNS and certificate (Porkbun).**
   - `terraform output acm_validation_records`: add the CNAME (host without `.attestlab.pro`). Wait for ISSUED:
     `aws acm describe-certificate --certificate-arn <arn> --query Certificate.Status`.
   - `terraform output porkbun_dns_records`: CNAME `reconcile`, `eka`, `gateway`, `auth`, `agent` to the ALB DNS name,
     and an ALIAS on the apex to the same name.
   - Set `acm_dns_validated = true`, plan, apply: HTTPS listener created, host rules move to it, HTTP redirects.
7. **Database bootstrap (once per stack).** RDS must be `available`:
   `eval "$(terraform output -raw db_bootstrap_run_task_command)"`, then
   `aws logs tail /ecs/platform-db-bootstrap --since 10m --profile portfolio --region ap-southeast-2` (expect `db bootstrap: done`).
   Then EKA migrations: `eval "$(terraform output -raw eka_migrate_run_task_command)"`.
   (reconcile-ai, ai-gateway, ops-agent and Keycloak migrate themselves at start.)
8. **Scale up.** `scripts/live-up.sh` (RDS start, then Redis + Keycloak, then the rest). Check with
   `scripts/live-status.sh` and `curl https://auth.attestlab.pro/realms/platform/.well-known/openid-configuration`
   (the `issuer` must be exactly `https://auth.attestlab.pro/realms/platform`). Demo users have no password in the
   realm file: set them through the admin console with a temporary `keycloak_admin_allowed_cidrs = ["<your IP>/32"]`
   (apply, set passwords, remove, apply).
9. **End of session.** `scripts/live-down.sh` (all services to 0, RDS stopped).
10. **Destroy** (when idle for more than about two days, or at the end): see the checklist below.

`initial_desired_count` only applies when a service is first created; afterwards the scripts own the task count
(`ignore_changes = [desired_count]`), so `terraform apply` never undoes a `live-down`.

## Cost estimate (USD, ap-southeast-2, ESTIMATES to verify in the Pricing Calculator)

Unit prices from guide Part 7: Fargate ARM 0.03732/vCPU-hr and 0.00409/GB-hr, public IPv4 0.005/hr, ALB about
0.0225/hr plus LCU, RDS db.t4g.micro about 0.016 to 0.025/hr, Secrets Manager 0.40/secret-month.

| Item (session running, every service at 1) | per hour |
|---|---|
| Fargate: 6 tasks at 0.5/1 GB (0.0228 each) | 0.137 |
| Fargate: EKA core 1 vCPU / 2 GB | 0.046 |
| Fargate: Redis, Prometheus, Alertmanager at 0.25/0.5 GB (0.0114 each) | 0.034 |
| Public IPv4: 10 tasks + 2 ALB nodes | 0.060 |
| ALB (hour + low LCU) | 0.025 to 0.033 |
| RDS db.t4g.micro | 0.016 to 0.025 |
| Secrets (9 incl. RDS master), RDS gp3 20 GB, EFS (a few MB), ECR storage, Cloud Map zone | about 0.010 |
| **Total running** | **about 0.33 to 0.35 / hour** (a 4-hour session about 1.4) |
| **Idle after `live-down`** (ALB + 2 IPv4 + storage + secrets + zone) | **about 0.045 / hour, about 33 / month** |

Not included: Bedrock tokens (cents per session, capped by the gateway's USD 0.20/tenant/day), OpenAI embedding calls,
CloudWatch Logs ingestion (0.76/GB after the free tier). Loki was dropped; EFS costs cents. Idle cost is mostly the
ALB: if no session is planned for two days or more, destroy and re-apply later (about 20 minutes plus the DB bootstrap).

## Destroy checklist

1. Capture evidence and the Cost Explorer figure.
2. `scripts/live-down.sh` (optional; destroy stops everything anyway).
3. `cd live && terraform plan -destroy -out=destroy.tfplan`, owner approves, `terraform apply destroy.tfplan`.
   - The anchor bucket has Object Lock GOVERNANCE: `force_destroy` deletes every version with governance bypass, so the
     owner session needs `s3:BypassGovernanceRetention` (an admin session has it). If it still fails, use guide Part 8 step 3.
   - Secrets are deleted immediately (recovery window 0), so a re-apply can reuse the names.
   - The RDS master secret is deleted by RDS together with the instance.
4. Delete the Porkbun records (validation CNAME, five CNAMEs, apex ALIAS) or leave them dangling until the next apply
   (a new ALB has a new DNS name: update them then).
5. Stray-resource check: guide Part 8.2 (ECS, ELB, RDS + snapshots + automated backups, NAT, EIPs, ENIs, VPC endpoints,
   log groups `/ecs/platform-*`, ECR, secrets incl. planned deletion, S3, EFS: `aws efs describe-file-systems`,
   Cloud Map: `aws servicediscovery list-namespaces`, Budgets stay by design).
6. Keep the state bucket (bootstrap) unless the whole project is over; then `cd bootstrap && terraform destroy` last.
7. Next day: Cost Explorer flat.

## Static checks (no AWS access needed)

```
export PATH="$LOCALAPPDATA/Microsoft/WinGet/Links:$PATH"     # Windows: winget-installed tools
terraform fmt -check -recursive
(cd bootstrap && terraform init -backend=false && terraform validate)
(cd live && terraform init -backend=false && terraform validate && terraform test)
tflint --init --config="$PWD/.tflint.hcl"
for d in bootstrap live modules/service; do (cd $d && tflint --config="$OLDPWD/.tflint.hcl"); done
checkov -d . --quiet --compact --framework terraform
grep -rn "aws_nat_gateway" --include=*.tf .                 # must print nothing
```

Deliberate cost and teardown choices are documented next to the resource as `#checkov:skip=ID:reason`: no Multi-AZ,
1-day log retention, public subnets with public task IPs, no access logs/WAF/flow logs, AWS-managed keys instead of
CMKs, no deletion protection.

## Known limits

- Never applied: IAM, Bedrock routing, EFS mount and Keycloak start-up timing are unverified on AWS.
- ai-gateway's catalogue row `bedrock-nova-micro` holds `amazon.nova-micro-v1:0` (in-region model, not the `apac.`
  profile); IAM allows both. Moving the gateway to the APAC profile needs a gateway migration.
- ops-agent mail is not wired (ops-agent has plain SMTP only, no auth/TLS for SES). Runs are still recorded.
- EKA core metrics are admin-only in gateway auth mode, so Prometheus scrapes only the edge.
- Single-task services: a deploy stops the old task before the new one is healthy (minimum healthy 0%).
