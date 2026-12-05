# AWS Setup, Billing and Deployment Guide

> **Superseded (2026-12-05): see `END_TO_END_DEPLOYMENT_GUIDE.md`.** The region (`ap-south-1`, `us-east-1`), NAT gateway and Bedrock region information below is outdated. Current facts: Sydney `ap-southeast-2` only, no NAT, public-IP ARM64 Fargate tasks, APAC Nova inference profiles, PostgreSQL 17. Keep this file for account and billing background only.

Date: 2026-11-19  
Scope: reconcile-ai, ai-gateway, EKA, ops-agent, rero and the platform hub

> Documentation only. No AWS, Terraform apply or paid API call was made to write this guide. Figures not taken from a repo are estimates: verify with the AWS Pricing Calculator. Anything not found in the repos is marked **to be confirmed**.

## Contents

- [1. Overview and how to read this guide](#1-overview-and-how-to-read-this-guide)
  - [1.1 The projects and their roles](#11-the-projects-and-their-roles)
  - [1.2 Proven locally versus pending real AWS](#12-proven-locally-versus-pending-real-aws)
  - [1.3 How to read the rest](#13-how-to-read-the-rest)
- [2. AWS account and billing setup, step by step](#2-aws-account-and-billing-setup-step-by-step)
  - [2.1 Create the account](#21-create-the-account)
  - [2.2 Secure the root user](#22-secure-the-root-user)
  - [2.3 Daily identity: IAM Identity Center (preferred) or an IAM user with MFA](#23-daily-identity-iam-identity-center-preferred-or-an-iam-user-with-mfa)
  - [2.4 Region choice (check Bedrock first)](#24-region-choice-check-bedrock-first)
  - [2.5 Budgets, anomaly detection, tags, Cost Explorer, billing alarm](#25-budgets-anomaly-detection-tags-cost-explorer-billing-alarm)
  - [2.6 Bedrock model access](#26-bedrock-model-access)
  - [2.7 Service quotas (SageMaker GPU is often zero)](#27-service-quotas-sagemaker-gpu-is-often-zero)
  - [2.8 Credentials handling](#28-credentials-handling)
  - [2.9 GitHub OIDC for CI, and least-privilege IAM examples](#29-github-oidc-for-ci-and-least-privilege-iam-examples)
- [3. Usage and cost control](#3-usage-and-cost-control)
  - [3.1 Rough cost ranges per phase (ESTIMATES)](#31-rough-cost-ranges-per-phase-estimates)
  - [3.2 The main cost drivers](#32-the-main-cost-drivers)
  - [3.3 Deploy, record, destroy](#33-deploy-record-destroy)
  - [3.4 Per-session checklist](#34-per-session-checklist)
  - [3.5 Teardown checklist and finding stray resources](#35-teardown-checklist-and-finding-stray-resources)
  - [3.6 Reading the bill](#36-reading-the-bill)
  - [3.7 Spend cap per batch](#37-spend-cap-per-batch)
- [4. Individual deployment per project](#4-individual-deployment-per-project)
  - [4.1 reconcile-ai](#41-reconcile-ai)
  - [4.2 ai-gateway](#42-ai-gateway)
  - [4.3 EKA (enterprise-knowledge-assistant)](#43-eka-enterprise-knowledge-assistant)
  - [4.4 ops-agent](#44-ops-agent)
  - [4.5 rero](#45-rero)
- [5. Final integration deployment](#5-final-integration-deployment)
  - [5.1 Target AWS architecture](#51-target-aws-architecture)
  - [5.2 ECS Fargate versus EKS](#52-ecs-fargate-versus-eks)
  - [5.3 Identity: Keycloak, Cognito or Entra](#53-identity-keycloak-cognito-or-entra)
  - [5.4 Datastores, cache and messaging](#54-datastores-cache-and-messaging)
  - [5.5 Service-to-service auth and routing](#55-service-to-service-auth-and-routing)
  - [5.6 Service dependency table and ports](#56-service-dependency-table-and-ports)
  - [5.7 Ordered deployment runbook](#57-ordered-deployment-runbook)
  - [5.8 Evidence to capture per phase](#58-evidence-to-capture-per-phase)
  - [5.9 Cost estimate for a few-hour run](#59-cost-estimate-for-a-few-hour-run)
  - [5.10 Destroy runbook](#510-destroy-runbook)
- [6. Order of execution and approval gates](#6-order-of-execution-and-approval-gates)
  - [6.1 Order (cheapest first)](#61-order-cheapest-first)
  - [6.2 Approval gates before any spend](#62-approval-gates-before-any-spend)
  - [6.3 What the AI assistant will and will not do](#63-what-the-ai-assistant-will-and-will-not-do)
- [7. Appendices](#7-appendices)
  - [Appendix A: environment variable names per service (names only)](#appendix-a-environment-variable-names-per-service-names-only)
  - [Appendix B: IAM policy snippets](#appendix-b-iam-policy-snippets)
  - [Appendix C: command cheat sheet](#appendix-c-command-cheat-sheet)
  - [Appendix D: glossary](#appendix-d-glossary)
  - [Appendix E: troubleshooting](#appendix-e-troubleshooting)
  - [Appendix F: links to repo docs and evidence IDs](#appendix-f-links-to-repo-docs-and-evidence-ids)
  - [Appendix G: items marked to be confirmed](#appendix-g-items-marked-to-be-confirmed)


# 1. Overview and how to read this guide

This guide is the single place that explains how the owner takes the portfolio platform from 'proven locally' to 'deployed, evidenced and destroyed on real AWS' without surprise bills. It covers the AWS account and billing setup, cost control, one deployment recipe per project, the combined final integration deployment, the order of execution and the approval gates, and appendices (environment variable names, IAM snippets, commands, glossary, troubleshooting).

Everything here is derived from the repositories (READMEs, ADRs, Terraform, Helm, Kubernetes, Compose and CI files). Where a fact was not found in a repo it is marked **to be confirmed**. Dollar figures that do not come from a repo are **estimates**: verify them with the AWS Pricing Calculator and the AWS pricing pages before spending. This document is documentation only. No AWS call, no Terraform apply and no paid API call was made to write it.


## 1.1 The projects and their roles

| Project | Role | Stack | AWS path in the repo |
|---|---|---|---|
| reconcile-ai | System of record for reconciliation breaks, AI investigation, audit chain | Spring Boot 3.5.16, Java 21, Postgres + pgvector, Spring AI 1.1.8, Angular UI | `infra/terraform` (modules + envs/demo + envs/localstack), `deploy-aws.yml`, `k8s/` (base, kind, keda) |
| ai-gateway | Governed chat-completion gateway (ledger, budgets, routing, guardrails), console | Java, Postgres 16, Redis, optional Kafka outbox; OpenAI and Bedrock providers | `infra/terraform` (64 resources, never applied), `deploy/helm/ai-gateway`, `infra-plan.yml`, `image.yml` |
| EKA (enterprise-knowledge-assistant) | Retrieval service: Python/FastAPI core + Java edge gateway + worker | Python RAG, Java Spring Cloud Gateway edge, Postgres + pgvector, Redis | `infra/aws` (ECS Fargate, RDS, ElastiCache, WAF, alarms, deploy role), `deploy.yml` |
| ops-agent | LangChain4j incident-triage agent; reads alerts, calls the gateway for the model | Java, Postgres, Prometheus/Loki/health tools (read-only), SMTP | Dockerfile, `deploy/compose.yaml`, `deploy/k8s/ops-agent-networkpolicy.yaml`; no Terraform (to be confirmed) |
| rero | Bounded recommendation run (experiment); evaluated and CUT (disabled by default) | Python service, LangGraph, SQLite file | None needed. No AWS required. |
| platform (hub) | Keycloak realm, Compose, contracts, tracker, evidence register | Keycloak realm JSON, Compose files, JSON Schemas | Local only; no deployment of its own |


## 1.2 Proven locally versus pending real AWS

The tracker (`platform/docs/STATUS_TRACKER.md`) and the evidence register (`platform/evidence/EVIDENCE_REGISTER.md`) are the source of truth. In short: all application behaviour, the Terraform static checks, LocalStack applies and the local drills are proven. What is **not** proven is anything that needs a real AWS account.

| Tracker ID | What it is | Repos | State |
|---|---|---|---|
| PQ1.2.6 | Live Bedrock runs and OpenAI vs Bedrock comparison (reconcile-ai 4D, ai-gateway 11.9, EKA live Bedrock test) | reconcile-ai, ai-gateway, EKA | Pending. Adapters proven against fake Converse endpoints (E-56). |
| Q4.6 | Optional AWS deploy-record-destroy of the platform | platform, reconcile-ai | Pending real AWS. LocalStack apply/destroy proven in CI (47 resources, E-57). |
| D1.2.8 / PQ1.2.8 | Real AWS runs: Q4.6, S3 export, `terraform apply`, log shipping, anchoring to real S3 | platform, reconcile-ai, all | Pending. MinIO anchoring proven only (E-54). |
| D1.2.9 | ai-gateway Terraform apply and GitHub OIDC; EKA Terraform gaps (ops-agent on ECS, WAF, CI deploy role) | ai-gateway, EKA | Pending. Terraform written and validated, never applied. |
| PQ1.2.5 | EKA real ECS register-task-definition and deploy; real CloudWatch alarm timing | EKA | Partly done: `jq` step 7/7 and LocalStack alarm drill passed (E-45). Real ECS pending. |
| D1.2.10 | Embedding fine-tune on SageMaker, only with a real corpus and an evaluation harness | ai-gateway, EKA | Pending. Dry run prints the command only (`docs/evidence/phase14/sagemaker-plan.txt`). |
| D1.2.11 / PQ1.2.7 | Real SMTP delivery (alerts, triage reports, notifications) | reconcile-ai, ai-gateway, EKA, ops-agent | Pending. Mailpit proven only. |
| D1.2.6 | Hosted identity provider (Entra ID or similar) beside Keycloak | EKA | Pending real tenant. |
| GW-2 (residual) / E-62 | Live Bedrock tool calling through the gateway (proven on stub and OpenAI) | ai-gateway | Pending. Runbook: `docs/runbooks/bedrock-tool-calling-live.md`. |
| EKA-RM | 5 EKA tests skipped without `EKA_TEST_REAL_MODEL=1` (live model) | EKA | Pending, paid run needs approval. |


## 1.3 How to read the rest

- Section 2 is a one-time account and billing setup. Do it before anything else; it costs nothing.
- Section 3 is the cost-control discipline. Read it before every session.
- Section 4 has one deployment recipe per project, in the same shape: needs, AWS services, diagram, repo path, IAM, network, observability, cost, steps, pending items.
- Section 5 is the combined target architecture and the ordered runbook for the final integration.
- Section 6 is the order of execution and the approval gates. Section 7 holds the appendices.
- Conventions: `<ACCOUNT_ID>`, `<OWNER>/<REPO>`, `<REGION>` are placeholders. Environment variables are given by name only. No account IDs, secrets or personal data appear in this document.


# 2. AWS account and billing setup, step by step


## 2.1 Create the account

1. Go to the AWS sign-up page and create a standalone account with a dedicated mailbox that the owner controls (a mailbox that is not used for anything else makes billing mail easy to find).
2. Add a payment method (a credit or debit card). Bedrock, SageMaker and the other services here are billed in arrears to this method. Turn on the receipt e-mails.
3. Choose a support plan: the free Basic plan is enough for this portfolio work.
4. Free tier: the free tier rules (what is included, how long, which services) change over time. **Verify on the AWS pricing page** and in the Billing console 'Free Tier' page. Do not assume NAT gateways, load balancers, RDS Multi-AZ, ElastiCache, WAF or Bedrock tokens are free.


## 2.2 Secure the root user

1. Sign in as root once. Enable **MFA on the root user** (a passkey or an authenticator app; keep a second factor).
2. **Never create access keys for root.** If any exist, delete them.
3. Set the account alternate contacts (billing, security) so budget and security mail is not missed.
4. Store the root credentials offline. Use root only for the few tasks that need it (closing the account, some billing settings, support plan changes).


## 2.3 Daily identity: IAM Identity Center (preferred) or an IAM user with MFA

Preferred: **IAM Identity Center** with one user and a permission set. It issues short-lived credentials through `aws sso login`, so no long-lived key ever sits on disk. Fallback if Identity Center is not wanted: one IAM user with MFA and a role it assumes. Either way, no access key is ever committed to git or written into a repo file.

1. Enable IAM Identity Center in the chosen home region (the region cannot be moved later without recreating it).
2. Create the owner user, enable MFA, and create a permission set. For the first one-off setup, an administrator-like set is acceptable (the repo READMEs say so). Plan to replace it with a narrower set for routine work (see 2.9 Terraform applier role).
3. Assign the user and the permission set to the account.
4. On the laptop: `aws configure sso`, then `aws sso login --profile <PROFILE>`; confirm with `aws sts get-caller-identity` that the ARN is the SSO role and not root.

```
aws configure sso                       # one-time: start URL, region, account, permission set
aws sso login --profile platform       # opens the browser; credentials last hours, not months
aws sts get-caller-identity --profile platform
export AWS_PROFILE=platform            # PowerShell: $env:AWS_PROFILE = "platform"
```


## 2.4 Region choice (check Bedrock first)

The repos use two regions on purpose: reconcile-ai defaults the stack to `ap-south-1` (Mumbai) and Bedrock to `us-east-1` (its README says us-east-1 has the widest model choice); ai-gateway defaults to `us-east-1`. EKA's region default is to be confirmed (variable `region` in `infra/aws/variables.tf`).

1. Decide the model first. The defaults in the repos are Amazon Nova Lite (`amazon.nova-lite-v1:0`, reconcile-ai) and Amazon Nova Micro (`amazon.nova-micro-v1:0`, ai-gateway). EKA's chat model is the variable `chat_model`.
2. Check availability **before** choosing the region: `aws bedrock list-foundation-models --region <REGION> --by-provider amazon`. Some models are only offered through cross-region inference profiles in some regions. Verify in the Bedrock console and docs.
3. Prefer one region for the whole integrated run to avoid cross-region data transfer charges and latency. A separate Bedrock region is supported by the repos (`bedrock_region`, `GATEWAY_BEDROCK_REGION`, `AWS_REGION`/`BEDROCK_CHAT_MODEL`) but adds latency and a cross-region path; keep it only if the model you need is not in the stack region.
4. Record the decision (region, model ids) in the evidence note for the run.


## 2.5 Budgets, anomaly detection, tags, Cost Explorer, billing alarm

1. **Billing access for IAM:** in the account settings enable 'IAM user and role access to Billing information', so the Identity Center user can see Budgets and Cost Explorer.
2. **AWS Budgets:** create a monthly cost budget of **USD 20** with e-mail alerts at **50%, 80% and 100%** (use actual spend for 50 and 80, forecast for 100). reconcile-ai's Terraform `budget` module does this for its own stack (default USD 25; 50% and 80% actual, 100% forecast); create the account-level budget by hand once, so it exists even when no stack does.
3. **Cost Anomaly Detection:** create a monitor (AWS services) and a subscription with an e-mail alert at a low absolute threshold (for example USD 5). It catches a forgotten NAT gateway or load balancer.
4. **Cost allocation tags:** every resource carries `project=<name>` and `env=<demo|dev>`. Activate the two keys in Billing > Cost allocation tags (activation takes up to about a day to show in reports). Whether each repo's Terraform applies these tags through `default_tags` is **to be confirmed**; check `versions.tf` or provider blocks and add `default_tags` if missing.
5. **Cost Explorer:** enable it (first data appears after about a day). Group by Service and by the `project` tag.
6. **CloudWatch billing alarm (backup):** billing metrics live only in `us-east-1`. Enable 'Receive Billing Alerts' in Billing preferences, then create an alarm on `AWS/Billing EstimatedCharges` (USD 15) that notifies an SNS topic with the owner's e-mail. Confirm the SNS subscription from the inbox.
7. Test the alert path once (a low temporary threshold) so the first real alert is not the first test.

```
# Optional CLI form of the account budget (the console is fine too). Needs the budgets:* permission.
aws budgets create-budget --account-id <ACCOUNT_ID> --budget file://budget.json \
  --notifications-with-subscribers file://notifications.json
```


## 2.6 Bedrock model access

- In the Bedrock console, open Model access in the chosen region and request or confirm access to the model(s) named in section 2.4. The repo READMEs say to enable access in the console; the exact console flow has changed over time, so follow the current console text and the AWS documentation.
- Some providers (for example Anthropic models) ask for a use-case form. The Amazon Nova models used as defaults here do not need a third-party agreement (verify for the chosen region).
- Prove access with the smallest possible call (a few tokens) and read the response. Cost is a fraction of a cent; ask the owner before running it (section 6).

```
aws bedrock-runtime converse --region <REGION> --model-id amazon.nova-micro-v1:0 \
  --messages '[{"role":"user","content":[{"text":"ping"}]}]' \
  --inference-config '{"maxTokens":16}'
```


## 2.7 Service quotas (SageMaker GPU is often zero)

- New accounts frequently have a quota of **0** for GPU training instances. The ai-gateway fine-tune uses one `ml.g5.xlarge` for at most an hour (`scripts/sagemaker_finetune.sh`). Check Service Quotas > SageMaker > 'ml.g5.xlarge for training job usage' and request an increase early; approval can take days.
- Also check: Fargate vCPU limits, Elastic IPs (each NAT gateway needs one), VPCs per region, and Bedrock tokens per minute for the chosen model (a low default can throttle an evaluation run).
- Quota requests are free. Quotas do not cost money; the resources do.

```
aws service-quotas list-service-quotas --service-code sagemaker --region <REGION> \
  --query "Quotas[?contains(QuotaName,'g5.xlarge') && contains(QuotaName,'training')]"
aws service-quotas get-service-quota --service-code ec2 --quota-code L-0263D0A3   # Elastic IPs
```


## 2.8 Credentials handling

- **Short-lived SSO:** `aws sso login`; credentials expire and refresh. This is the default for the owner's laptop.
- **Environment variables:** `AWS_PROFILE`, `AWS_REGION` and similar names are set per shell. Provider keys (`OPENAI_API_KEY`) are exported in the shell or read from the git-ignored `.env`; never written to a tracked file.
- **Never in git:** no access key, secret, `.env`, `terraform.tfvars` with secrets, state file or `backend.hcl` is committed. The repos git-ignore `terraform.tfvars` and `*.auto.tfvars`; confirm with `git status` before the owner commits.
- **Runtime:** containers get AWS access from their ECS task role. The reconcile-ai, ai-gateway and EKA Terraform all say 'no AWS access keys anywhere'. Secrets that the apps need are placed in Secrets Manager out of band with `aws secretsmanager put-secret-value`, so Terraform state never holds them (reconcile-ai and EKA do this for the OpenAI key and SMTP password).
- **State bucket:** Terraform state contains generated database passwords and signing keys (reconcile-ai, ai-gateway READMEs). Keep the state bucket private, versioned and encrypted, and never let CI read it with a role that can write.
- **CI:** GitHub OIDC instead of stored keys (next section).


## 2.9 GitHub OIDC for CI, and least-privilege IAM examples

All three AWS-capable repos create a GitHub OIDC provider and short-lived roles: reconcile-ai (`modules/ci`: a plan role and a deploy role), ai-gateway (`oidc.tf`: read-only plan role, main branch only) and EKA (`deploy_role.tf`: one repository and one branch, cannot change infrastructure). An account can hold only one OIDC provider for the GitHub issuer; set `create_oidc_provider = false` (reconcile-ai) or `create_github_oidc_provider = false` (EKA) for the second and later stacks. ai-gateway's `oidc.tf` creates the provider whenever `github_repository` is set, so it must be the only creator or be adapted (to be confirmed).

The snippets below are examples that mirror what the repos' Terraform already grants. Replace the placeholders; do not paste account IDs into documents or commits.


### (a) Bedrock invoke scoped to model ARNs (task role)

```
{
  "Version": "2012-10-17",
  "Statement": [{
    "Sid": "InvokeApprovedBedrockModels",
    "Effect": "Allow",
    "Action": ["bedrock:InvokeModel"],
    "Resource": [
      "arn:aws:bedrock:<REGION>::foundation-model/amazon.nova-lite-v1:0",
      "arn:aws:bedrock:<REGION>::foundation-model/amazon.nova-micro-v1:0"
    ]
  }]
}
// reconcile-ai: modules/app (no Bedrock permission unless a model is named).
// ai-gateway: one model. EKA grants bedrock:InvokeModel* (see infra/aws/iam.tf).
// If a cross-region inference profile is used, its ARN must be allowed too (verify).
```


### (b) S3 audit-anchoring bucket (reconcile-ai task role)

```
{
  "Version": "2012-10-17",
  "Statement": [
    {"Sid": "WriteAndReadAuditAnchors", "Effect": "Allow",
     "Action": ["s3:PutObject", "s3:PutObjectRetention", "s3:GetObject", "s3:GetObjectVersion"],
     "Resource": "arn:aws:s3:::reconcile-audit-anchors-<ACCOUNT_ID>/*"},
    {"Sid": "AnchorKeyUse", "Effect": "Allow",
     "Action": ["kms:GenerateDataKey", "kms:Decrypt"],
     "Resource": "arn:aws:kms:<REGION>:<ACCOUNT_ID>:key/<KEY_ID>"}
  ]
}
// Bucket: Object Lock, versioned, KMS-encrypted, TLS-only, public access blocked
// (modules/storage). Demo lock mode is GOVERNANCE, 1-day retention, so destroy can empty it.
```


### (c) Terraform applier role (owner session, not CI)

The repos assume the owner applies from their own session. A narrow applier role is a good habit: it can create the service families used here, but not IAM users, access keys or organization settings. The list below is a starting point derived from the resource types in the repos; run `terraform plan` and widen only what a real error demands. Services touched: EC2/VPC, ECS, ECR, ELB, RDS, ElastiCache, S3, KMS, Secrets Manager, CloudWatch Logs and alarms, SNS, SQS, WAFv2, Application Auto Scaling, Cloud Map, Budgets, IAM roles, policies and the OIDC provider.

```
{
  "Version": "2012-10-17",
  "Statement": [
    {"Sid": "ServiceFamilies", "Effect": "Allow",
     "Action": ["ec2:*", "ecs:*", "ecr:*", "elasticloadbalancing:*", "rds:*", "elasticache:*",
                "s3:*", "kms:*", "secretsmanager:*", "logs:*", "cloudwatch:*", "sns:*", "sqs:*",
                "wafv2:*", "application-autoscaling:*", "servicediscovery:*", "budgets:*"],
     "Resource": "*", "Condition": {"StringEquals": {"aws:RequestedRegion": ["<REGION>", "us-east-1"]}}},
    {"Sid": "RolesForTheStack", "Effect": "Allow",
     "Action": ["iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:PassRole", "iam:TagRole",
                "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:GetRolePolicy",
                "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:ListRolePolicies",
                "iam:ListAttachedRolePolicies", "iam:CreateOpenIDConnectProvider",
                "iam:DeleteOpenIDConnectProvider", "iam:GetOpenIDConnectProvider"],
     "Resource": ["arn:aws:iam::<ACCOUNT_ID>:role/<NAME_PREFIX>-*",
                  "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"]},
    {"Sid": "DenyUserAndKeyCreation", "Effect": "Deny",
     "Action": ["iam:CreateUser", "iam:CreateAccessKey", "organizations:*", "account:*"],
     "Resource": "*"}
  ]
}
// Also add bedrock:*, sagemaker:* only for the sessions that need them (sections 4.2 and 6).
```


### (d) GitHub OIDC deploy role trust policy, scoped to repository and branch

```
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {"Federated":
      "arn:aws:iam::<ACCOUNT_ID>:oidc-provider/token.actions.githubusercontent.com"},
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": {
        "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
        "token.actions.githubusercontent.com:sub": "repo:<OWNER>/<REPO>:ref:refs/heads/main"
      }
    }
  }]
}
// ai-gateway oidc.tf and EKA deploy_role.tf pin repo + branch exactly like this.
// reconcile-ai modules/ci uses StringLike on :sub with var.plan_subjects / var.deploy_subjects
// (the deploy subject can be an environment, e.g. repo:<OWNER>/<REPO>:environment:aws-demo).
```

> The deploy role in all three repos can push an image and update one ECS service, and cannot create or change infrastructure, read secrets or read data. Keep it that way: apply and destroy stay with the owner.


# 3. Usage and cost control


## 3.1 Rough cost ranges per phase (ESTIMATES)

> Estimates only. The hourly numbers marked 'repo' are quoted from the repo's own README; all others are the author's rough sums of list prices and must be verified with the AWS Pricing Calculator for the chosen region. Prices change; Bedrock token prices differ per model and region.

| Phase | What runs | Rough cost (estimate) | Source |
|---|---|---|---|
| A. Account setup | Budgets, anomaly detection, tags | 0 USD | Free features |
| B. Bedrock live runs | A few calls; reconcile-ai 28-case eval; gateway tool-calling loop | Under 1 to 2 USD for tokens | ai-gateway runbook says a two-step loop is 'well under one US cent' |
| C. S3 anchoring | One bucket, one KMS key, a few objects | Cents (KMS key is billed monthly; verify) | reconcile-ai `modules/storage` |
| D1. reconcile-ai stack | NAT, ALB, RDS micro, 2 Fargate tasks (1 vCPU, 2 GB) | About 0.20 USD/hour; 1 to 3 USD for a few hours plus model calls | Repo (infra/README.md) |
| D2. ai-gateway stack | NAT, ALB, RDS micro, 2 Fargate tasks + ADOT sidecar, 2 ElastiCache nodes | About 0.25 to 0.40 USD/hour (estimate) | Repo gives no figure ('none was measured') |
| D3. EKA stack | ALB, 2+ Fargate API tasks, worker, RDS, ElastiCache, WAF; public subnets (no NAT) | Repo: 80 to 120 USD/month, 3 to 4 USD/day; re-estimate after the WAF and Redis additions | Repo (infra/aws/README.md) |
| D4. ops-agent | One small Fargate task + Postgres | About 0.02 USD/hour on top of a shared DB (estimate) | No Terraform in repo (to be confirmed) |
| E. Integration (few hours) | All services, one shared network, Keycloak, SES | About 0.6 to 1.0 USD/hour; 3 to 8 USD for a 4-hour session incl. logs and model calls (estimate) | Section 5.9 |
| F. SageMaker fine-tune | One ml.g5.xlarge, at most one hour | Low single-digit USD per hour (estimate; verify price and quota) | ai-gateway `scripts/sagemaker_finetune.sh` |


## 3.2 The main cost drivers

| Driver | Why it matters | Mitigation |
|---|---|---|
| NAT gateway | About 0.045 USD/hour plus per-GB data processing, whether or not traffic flows (reconcile-ai, ai-gateway use one NAT each) | Destroy after the session; one NAT not one per zone (already the design); S3 gateway endpoint exists in reconcile-ai `modules/network` |
| Application Load Balancer | About 0.023 USD/hour plus LCU | Destroy; one shared ALB in the integration |
| RDS PostgreSQL | db.t4g.micro about 0.018 USD/hour, plus storage and backups; keeps billing while stopped for storage | Destroy; no Multi-AZ; snapshots deleted (`skip-final-snapshot` on throwaway restore copies) |
| Fargate tasks | Per vCPU-hour and GB-hour; 2 tasks of 1 vCPU / 2 GB is about 0.11 USD/hour (repo) | Scale to 0 or destroy; keep desired count at the minimum |
| ElastiCache | Billed per node-hour (ai-gateway: two groups; EKA: one) | Destroy; skip where the repo allows (reconcile-ai demo has none) |
| WAF (EKA) | Per web ACL, per rule and per request (the EKA README estimates about 5 USD plus per-request a month) | Destroy; or leave out in a short session and record the WAF as validated only |
| Bedrock tokens | Per input and output token; evaluation loops multiply calls | Cap tokens (reconcile-ai caps output at 700 tokens), use the cheapest model, ledger budgets in the gateway, ask before each run |
| SageMaker | GPU instance per hour, plus S3 and logs; quota may be zero | Only with a real corpus and an evaluation harness; `StoppingCondition` of one hour; dry run first |
| CloudWatch Logs and metrics | Ingestion, storage, custom metrics (ADOT/EMF), Container Insights | Retention 7 days (gateway sets 7); delete log groups on destroy |
| Leftovers | Unattached Elastic IPs, snapshots, ECR images, S3 versions, Object Lock buckets | Teardown checklist (3.5) |


## 3.3 Deploy, record, destroy

The discipline: create the stack, collect the evidence, and destroy it the same session. A stack left running for a month costs roughly 140 USD for reconcile-ai alone (repo figure). The budget only warns; destroying is the real control. Each repo already documents the cycle: reconcile-ai `infra/README.md`, ai-gateway `infra/terraform/README.md` (deploy, record, destroy, rebuild) and EKA `infra/aws/README.md`.

```
   plan (free)        apply (spend starts)      record evidence          destroy (spend stops)
  +-----------+      +--------------------+     +-----------------+      +---------------------+
  | read the  | ---> | terraform apply    | --> | screenshots,    | ---> | terraform destroy   |
  | plan, set |      | image push, secrets|     | outputs, costs, |      | verify no leftovers |
  | cap, tags |      | health gate        |     | measured numbers|      | cost next day       |
  +-----------+      +--------------------+     +-----------------+      +---------------------+
        ^                                                                          |
        +------------------ stop and destroy if any gate fails -------------------+
```


## 3.4 Per-session checklist

| Step | Check | Done |
|---|---|---|
| 1 | Owner approved the spend cap for this batch (section 3.7 and 6.2) | [ ] |
| 2 | `aws sts get-caller-identity` shows the SSO role, not root; correct account and region | [ ] |
| 3 | Budget (50/80/100%) and the billing alarm exist and the e-mail is confirmed | [ ] |
| 4 | `allowed_cidrs` is the owner's current public IP /32 (it changes); never 0.0.0.0/0 | [ ] |
| 5 | Images built and pushed with an immutable tag (commit sha); no `latest` | [ ] |
| 6 | Secrets put in Secrets Manager by CLI; none in tfvars or git | [ ] |
| 7 | `terraform plan` read; resource count and public endpoints match the README | [ ] |
| 8 | Tags `project` and `env` present on the stack | [ ] |
| 9 | Evidence folder created (date-stamped) before apply | [ ] |
| 10 | Timer or calendar reminder set for the destroy time | [ ] |


## 3.5 Teardown checklist and finding stray resources

1. `terraform destroy` in every root that was applied, in reverse order (section 5.10). Read the plan; confirm.
2. Confirm `terraform state list` prints nothing for each root.
3. Check the expensive three in the console: NAT gateways, load balancers, RDS instances (also ElastiCache and Elastic IPs).
4. S3: the anchor bucket uses Object Lock GOVERNANCE with 1-day retention in the demo so it can be emptied. A COMPLIANCE bucket cannot be emptied until retention ends. The state bucket stays (cents); delete it by hand only when finished for good.
5. Secrets: reconcile-ai's destroy removes secrets immediately (recovery window 0). Check other stacks for secrets scheduled for deletion that still bill.
6. **Resource Explorer / Tag Editor:** enable AWS Resource Explorer with an aggregator index; search `tag.key:project` for anything left. In Tag Editor, search all regions for `project` and `env` tags. Untagged strays need a search by service.
7. **Cost Explorer next day:** group by Service for the session dates. Any service still accruing after the destroy is a leftover. Check again after two days (data lags).
8. Record the final cost number in the evidence note.

```
aws ec2 describe-nat-gateways --filter Name=state,Values=available --region <REGION>
aws elbv2 describe-load-balancers --region <REGION> --query "LoadBalancers[].LoadBalancerName"
aws rds describe-db-instances --region <REGION> --query "DBInstances[].DBInstanceIdentifier"
aws elasticache describe-replication-groups --region <REGION> \
  --query "ReplicationGroups[].ReplicationGroupId"
aws ec2 describe-addresses --region <REGION> --query "Addresses[?AssociationId==null]"
aws resourcegroupstaggingapi get-resources --tag-filters Key=project --region <REGION> \
  --query "ResourceTagMappingList[].ResourceARN"
```


## 3.6 Reading the bill

- Cost Explorer, daily granularity, filter by tag `project`. Expect NAT gateway hours and load balancer hours to lead the chart during a session.
- Cost and Usage Report and Billing Conductor are not needed at this scale.
- Bedrock charges appear under 'Amazon Bedrock'; the gateway's own ledger (`invocation_ledger`) and reconcile-ai's `llm_call` table give per-call token counts to cross-check.


## 3.7 Spend cap per batch

> Caps are proposals for the owner to approve. The monthly budget of USD 20 covers batches 0 to 3 if each stack is destroyed the same day. Raise the budget temporarily (for example USD 30) for the month of batch 4 or 5, and lower it afterwards.

| Batch | Scope | Proposed cap (USD) | Hard stop |
|---|---|---|---|
| 0 | Account, billing, SSO, quotas request | 0 | n/a |
| 1 | Bedrock: smoke call, reconcile-ai 4D live eval, gateway tool-calling loop, EKA live Bedrock test | 2 | Stop when ledger or Cost Explorer shows the cap |
| 2 | S3 anchoring against a real bucket (one session) | 1 | Destroy bucket and key the same day |
| 3a | reconcile-ai demo stack (a few hours) | 5 | Destroy at end of session |
| 3b | ai-gateway reference stack incl. restore drill | 5 | Destroy at end of session |
| 3c | EKA stack incl. WAF and alarm drill | 5 | Destroy at end of session |
| 3d | ops-agent on AWS (needs Terraform first, to be confirmed) | 1 | Part of batch 4 |
| 4 | Integrated run (few hours) | 12 | Destroy at end of session |
| 5 | SageMaker embedding fine-tune, only with a real corpus and eval harness | 10 | One-hour StoppingCondition; quota first |


# 4. Individual deployment per project

Each subsection has the same shape. Port numbers and file paths come from the repos. Where a health path or a setting was not found it is marked to be confirmed.


## 4.1 reconcile-ai


### What it needs

| Item | Detail |
|---|---|
| Runtime | Java 21 JRE image (`Dockerfile`: Maven build on JDK 21, runs as UID 10001, `EXPOSE 8080`, `JAVA_TOOL_OPTIONS` MaxRAMPercentage=70) |
| Database | PostgreSQL 16 with pgvector; two roles (owner for Flyway, app role under row-level security) |
| Optional | Redis (semantic cache, shared rate limit, `SSE_FANOUT=redis`); Kafka (`KAFKA_ENABLED`, off by default); S3 (audit anchoring); Bedrock or OpenAI (chat); embeddings always need `OPENAI_API_KEY` |
| Secrets | DB owner and app credentials, audit anchor Ed25519 key pair, `OPENAI_API_KEY` (all in Secrets Manager in the Terraform) |
| Ports | 8080 in the container (8085 in the platform Compose). Health: `/actuator/health/liveness`, `/actuator/health/readiness`; metrics `/actuator/prometheus` |
| Key env var names | `DB_URL`, `DB_USER`, `DB_PASSWORD`, `DB_APP_USER`, `DB_APP_PASSWORD`, `OPENAI_API_KEY`, `OPENAI_CHAT_MODEL`, `BEDROCK_CHAT_MODEL`, `AWS_REGION`, `AUDIT_ANCHOR_ENABLED`, `AUDIT_ANCHOR_S3_BUCKET`, `AUDIT_ANCHOR_S3_REGION`, `AUDIT_ANCHOR_LOCK_MODE`, `AUDIT_ANCHOR_RETENTION_DAYS`, `OIDC_ISSUER_URI`, `OIDC_AUDIENCE`, `SSE_FANOUT` (full list in Appendix A) |
| Spring profile | `chat_profile` variable: `mock-llm` (default, no model calls), `openai`, `bedrock` |


### AWS services

VPC (2 public + 2 private subnets, one NAT, S3 gateway endpoint, flow logs), ALB, ECS Fargate (2 tasks, 1 vCPU / 2 GB, CPU autoscaling), ECR (immutable tags, lifecycle), RDS PostgreSQL 16 db.t4g.micro single zone, S3 Object Lock anchor bucket + KMS key, Secrets Manager (db, anchor, openai), CloudWatch Logs, AWS Budgets, optional GitHub OIDC roles. Bedrock is called through the task role when `chat_profile = bedrock`.


### Deployment architecture

```
  Owner IP /32
      |
      v  (80, or 443 with certificate_arn)
  +-------------------------- VPC ---------------------------------------------------+
  |  public subnets            |  private subnets                                    |
  |  +-------+   +---------+   |  +-----------------+     +----------------------+ |
  |  |  ALB  |-->|   NAT   |   |  | ECS Fargate x2  |---->| RDS Postgres 16      | |
  |  +---+---+   +----+----+   |  | reconcile-ai    | 5432| + pgvector (no public| |
  |      |            |        |  | :8080           |     | address)             | |
  |      +------------|------->|  +--+-----+-----+--+     +----------------------+ |
  |                   |        |     |     |     |                                  |
  +-------------------|--------+-----|-----|-----|----------------------------------+
                      v              v     v     v
          OpenAI / Bedrock (HTTPS)  S3 anchor  Secrets   CloudWatch Logs
                                    bucket+KMS Manager   (+ VPC flow logs)
```


### Terraform, CI and Kubernetes path in the repo

| Path | What it is |
|---|---|
| `infra/terraform/modules/{network,database,secrets,storage,app,ci,budget}` | Seven modules |
| `infra/terraform/envs/demo` | The real demo environment (variables: `region`, `name_prefix`, `allowed_cidrs`, `budget_emails`, `monthly_budget_usd`, `chat_profile`, `bedrock_model_id`, `bedrock_region`, `image_tag`, `certificate_arn`, `oidc_issuer_uri`, `anchor_lock_mode`, `anchor_retention_days`, `github_repository`, `create_oidc_provider`, `state_bucket`). Outputs: `app_url`, `ecr_repository_url`, `cluster_name`, `service_name`, `openai_secret_arn`, `anchor_bucket`, `ci_deploy_role_arn`, `ci_plan_role_arn` |
| `infra/terraform/envs/localstack` | Free emulator apply (network, secrets, storage, ci); proof `docs/proof/4e-localstack-apply-2026-11-10.md` |
| `.github/workflows/deploy-aws.yml` | Manual. `plan` (read-only) or `deploy` (build, push to ECR, roll out); needs environment `aws-demo` with a reviewer |
| `k8s/base`, `k8s/overlays/{kind,keda,keda-kind-proof,keda-kind-real}` | Kustomize; HPA 2 to 6; KEDA scales on the investigation back-log. Proven on kind only (PQ1.2.1). For EKS: to be confirmed |
| `scripts/demo-golden-path.ps1` | Run against `app_url` after deploy |


### IAM roles

| Role | Grants |
|---|---|
| `<prefix>-execution` | AmazonECSTaskExecutionRolePolicy + `secretsmanager:GetSecretValue` on the three secrets |
| `<prefix>-task` | S3 put/get on the anchor bucket objects, `kms:GenerateDataKey/Decrypt` on the anchor key, `bedrock:InvokeModel` only on named model ARNs (none if no model is named). No wildcard actions |
| GitHub plan role | ReadOnly + read/write the one state key |
| GitHub deploy role | ECR push to one repository, ECS update on one service, PassRole for the two task roles |


### Networking and security

- ALB security group accepts only `allowed_cidrs` (0.0.0.0/0 refused by a test). App SG accepts only from the ALB; DB SG only from the app.
- RDS has no public address. Egress from the app is HTTPS (to OpenAI/Bedrock via NAT) and Postgres.
- TLS: HTTPS only if `certificate_arn` is set; otherwise HTTP on port 80 for the owner's address only. No real data over the HTTP demo.
- WAF, secret rotation, access logs, Multi-AZ and deletion protection are skipped on purpose and recorded as checkov skips (README, 'Design choices and honest limits').
- Static proof: `terraform fmt/validate/test` (38 mock runs), tflint, checkov (166 pass, 24 skipped with reasons).


### Observability

- CloudWatch Logs for the app and VPC flow logs; Container Insights availability to be confirmed.
- Prometheus scrape of `/actuator/prometheus` (`docker/observability`, `k8s` annotations); Grafana dashboard evidence in `docs/proof/5c-observability-dashboard-2026-11-15.md`; alert rules via Alertmanager (`docs/proof/4c-outage-drill-2026-11-10.md`). On AWS there is no Prometheus; a managed scrape is to be confirmed.


### Estimated cost

About 0.20 USD per hour (repo). A few hours is 1 to 3 USD plus model calls; about 140 USD a month if left running. Verify with the Pricing Calculator.


### Deploy, record, destroy

```
cd infra/terraform/envs/demo
cp terraform.tfvars.example terraform.tfvars   # allowed_cidrs, budget_emails, chat_profile
cp backend.hcl.example backend.hcl             # state bucket and region
terraform init -backend-config=backend.hcl
terraform plan
terraform apply -target=module.app.aws_ecr_repository.this     # 1. image repository only
# build and push the image with the git sha tag (immutable), then:
terraform apply -var "image_tag=<SHA>"                         # 2. everything else, about 10 minutes
aws secretsmanager put-secret-value --secret-id "$(terraform output -raw openai_secret_arn)" \
  --secret-string "$OPENAI_API_KEY"                            # key from the shell, never a file
aws ecs update-service --cluster "$(terraform output -raw cluster_name)" \
  --service "$(terraform output -raw service_name)" --force-new-deployment
# Record: docs/proof/aws-deploy-<date>.md (ECS 2 tasks, target group healthy, RDS, anchor object
# locked, CloudWatch logs, golden-path output, p50/p95, Cost Explorer number)
terraform destroy
```

Bedrock variant: set `chat_profile = "bedrock"` and the model id, enable model access in `bedrock_region`, and run the live 4D eval with `BEDROCK_LIVE=true` (the one command is in `docs/proof/4d-bedrock-fake-eval-2026-11-10.md`). Agent mode on Bedrock is not wired (single-call investigation works on both providers).


### Pending real AWS

- Everything in `terraform apply` against a real account: Q4.6 / D1.2.8 (the README says 'not yet run against a real AWS account').
- PQ1.2.6: Bedrock 4D.4 live row (root cause, route, citations, latency, cost all 'pending').
- S3 audit anchoring to a real Object Lock bucket (MinIO proven only, E-54). Real SMTP (D1.2.11 / PQ1.2.7). Redis/ElastiCache and MSK are not part of the demo stack (scale-out steps).


## 4.2 ai-gateway


### What it needs

| Item | Detail |
|---|---|
| Runtime | Java; distroless non-root image from `gateway-api/Dockerfile` (`EXPOSE 8080 9464`). A `usage-aggregator` image and a `gateway-console` web app (Vite build, `dist/`) also exist |
| Database | PostgreSQL 16 (Flyway creates the `vector` extension; `invocation_ledger`) |
| Cache / budget | Two Redis groups: budget and cache (TLS and auth) |
| Optional | Kafka for the outbox relay and the aggregator (off in the reference deployment); S3 export (`GATEWAY_EXPORT_*`); OpenAI key (`OPENAI_API_KEY`); Bedrock via the task role (no key setting) |
| Secrets | RDS-managed master password, Redis URLs, cache key (in Secrets Manager), OpenAI key (empty secret filled by CLI) |
| Ports | 8080 API, 9464 management. Probes: `/actuator/health/liveness`, `/actuator/health/readiness` (on 9464); Prometheus metrics on 9464 only (denied on the API port) |
| Key env var names | `GATEWAY_DB_URL/USER/PASSWORD`, `GATEWAY_JWT_ISSUER`, `GATEWAY_JWT_JWK_SET_URI`, `GATEWAY_JWT_AUDIENCE`, `GATEWAY_ROUTING_MODELS`, `GATEWAY_BEDROCK_REGION`, `GATEWAY_REDIS_BUDGET_URL`, `GATEWAY_REDIS_CACHE_URL`, `GATEWAY_CACHE_KEY`, `GATEWAY_OUTBOX_RELAY_ENABLED`, `OPENAI_API_KEY`, `GATEWAY_CONSOLE_ORIGINS` (Appendix A) |
| Models | Default `amazon.nova-micro-v1:0` (`bedrock_model_id`), routing `bedrock-nova-micro` |


### AWS services

VPC (2 public + 2 private), one NAT, ALB (HTTP or HTTPS), ECS Fargate (desired count 2, 1 vCPU / 2 GB, Container Insights on) with an ADOT sidecar, RDS PostgreSQL 16 (encrypted, 7-day backups), two ElastiCache Redis 7.1 groups, Secrets Manager, CloudWatch (log groups, EMF metrics, four alarms), SNS topic with optional e-mail, GitHub OIDC plan role, and an optional SageMaker fine-tune bucket + role (`enable_embedding_finetune`).


### Deployment architecture

```
  Owner IP /32 --> ALB (public) --> ECS Fargate x2: [ gateway :8080 | ADOT sidecar ]  (private)
                                         |   mgmt :9464 (health, metrics)   |
              +---------------+----------+------------+---------------------+---------------+
              v               v                       v                     v               v
        RDS Postgres 16   Redis "budget"        Redis "cache"          Bedrock (task     Secrets Manager
        (ledger, pgvector) (TLS, auth)          (TLS, auth, key)       role, 1 model)    (execution role)
                                                                             |
        ADOT -> CloudWatch (namespace AIGateway, EMF) -> 4 alarms -> SNS -> e-mail     NAT -> OpenAI (opt.)
```


### Terraform, Helm and CI path in the repo

| Path | What it is |
|---|---|
| `infra/terraform/*.tf` | `network`, `ecs`, `data`, `secrets`, `alarms`, `oidc`, `sagemaker_finetune`, `variables`, `outputs`, `versions`. Variables: `region`, `name`, `gateway_image` (digest), `desired_count`, `allowed_cidrs`, `certificate_arn`, `jwt_issuer`, `jwt_jwk_set_uri`, `jwt_audience`, `routing_models`, `bedrock_model_id`, `db_instance_class`, `redis_node_type`, `deletion_protection`, `alarm_email`, `github_repository`, `offline_plan`. Outputs: `endpoint`, `db_endpoint`, `alarm_topic`, `github_plan_role` |
| `docs/evidence/phase11/terraform-plan.txt` | The 64-resource plan, produced offline |
| `deploy/helm/ai-gateway` | Helm chart (2 replicas, HPA 2 to 6 at 70% CPU, PDB, NetworkPolicy, ServiceAccount with no token). Postgres, Redis and Kafka are external and named in values |
| `.github/workflows/image.yml` | Builds both images; manual `publish=true` pushes to GHCR with provenance, SBOM and cosign keyless signature |
| `.github/workflows/infra-plan.yml` | Manual read-only `terraform plan` through OIDC; needs variables `AWS_PLAN_ROLE_ARN`, `AWS_REGION`, `TF_STATE_BUCKET`, `TF_VARS` |
| `scripts/sagemaker_finetune.sh`, `infra/sagemaker` | Dry-run prints the `create-training-job` command unless `CONFIRM_SPEND=yes` |


### IAM roles

- Execution role: ECS managed policy + read only the task's secrets. Task role: `bedrock:InvokeModel` on one model ARN, plus metrics write for ADOT (`task_metrics`).
- GitHub plan role: ReadOnlyAccess, trust pinned to `repo:<OWNER>/<REPO>:ref:refs/heads/main`. There is no CI role that can apply.
- SageMaker role (only if enabled): trusts `sagemaker.amazonaws.com`, scoped to the fine-tune bucket and `/aws/sagemaker/TrainingJobs*` logs.


### Networking and security

- ALB SG accepts `allowed_cidrs`; tasks SG from the ALB; data SG from the tasks (Postgres 5432, Redis). Task egress: HTTPS, Postgres, Redis.
- HTTPS only with `certificate_arn`. JWT via `jwt_issuer` / `jwt_jwk_set_uri` (Keycloak or other OIDC); a value is required.
- The gateway never executes tools and holds the provider credentials; callers hold none (platform contract).


### Observability

- ADOT scrapes Prometheus metrics and writes them to CloudWatch as EMF (namespace `AIGateway`). The exact metric names reaching CloudWatch have not been seen yet (README: check after the first call).
- Alarms: `GatewayBudgetDenials`, `GatewayProviderErrorRatio`, `GatewayBudgetReconcileStale`, `GatewayOutboxLag` to SNS. Forcing recipes are in the README (tiny budget, wrong Bedrock region, scale to 0). `GatewayOutboxLag` will fire because the relay is off; that is expected.
- Local stack has Prometheus, Grafana, Alertmanager, OTel, Jaeger under `deploy/`.


### Estimated cost

The repo states no figure ('none was measured'). Estimate from the resource list: about 0.25 to 0.40 USD per hour (NAT, ALB, RDS micro, two 1 vCPU / 2 GB tasks, two cache nodes). Verify with the Pricing Calculator.


### Deploy, record, destroy

```
# once: enable Nova Micro model access; create the private, versioned, encrypted state bucket
# run the image workflow with publish=true, note the digest
cd infra/terraform                       # write owner.auto.tfvars (git-ignored): gateway_image, jwt_*,
                                         # allowed_cidrs (your /32), alarm_email, github_repository
terraform init -backend-config="bucket=<STATE_BUCKET>" -backend-config="key=ai-gateway/reference.tfstate" \
  -backend-config="region=<REGION>" -backend-config="encrypt=true" -backend-config="use_lockfile=true"
terraform plan -out=reference.tfplan
terraform apply reference.tfplan         # owner, with approval
# Record into docs/evidence/phase11/aws/: one governed call + ledger row, `aws ecs describe-services`,
# target group health, the 4 alarms OK, one forced alarm, the restore drill
aws secretsmanager put-secret-value --secret-id ai-gateway/openai-api-key --secret-string "$OPENAI_API_KEY"
terraform destroy                        # then: terraform state list prints nothing
terraform apply reference.tfplan         # 11.7 rebuild from the same commit, repeat one governed call
```


### Pending real AWS

- D1.2.9: never applied; 11.7 rebuild, restore drill, forced alarms and the CloudWatch metric names are all unrecorded.
- PQ1.2.6 / GW-2 / E-62: live Bedrock calls and live Bedrock tool calling (`docs/runbooks/bedrock-tool-calling-live.md`).
- D1.2.10: SageMaker fine-tune (no real corpus in the repo, by design; GPU quota). D1.2.11: real SMTP. GitHub OIDC apply. The console and Kafka/MSK are not in the reference stack.


## 4.3 EKA (enterprise-knowledge-assistant)


### What it needs

| Item | Detail |
|---|---|
| Runtime | Python/FastAPI core (`Dockerfile`, `EXPOSE 8000`), Java edge (`gateway/Dockerfile`, `EXPOSE 8080 8081`), worker (same image, no HTTP), optional EKA ops agent (`ops-agent/Dockerfile`, `EXPOSE 8090`) |
| Database | PostgreSQL 17 with pgvector (first migration enables it; one-off `migrate` task) |
| Cache | ElastiCache Redis 7.1 (shared rate limit; edge fails open) |
| Files | S3 bucket (`EKA_STORAGE_BACKEND`, `EKA_S3_BUCKET`) |
| Model | Bedrock via the task role (`EKA_CHAT_PROVIDER`, `EKA_CHAT_MODEL`, `EKA_BEDROCK_REGION`); no API key stored |
| Identity | External OIDC provider: `oidc_issuer`, `oidc_jwk_set_uri`, `oidc_audience` (this stack does not create one) |
| Secrets | Database URL, pseudonym secret, cache URL, ops-agent webhook and manual secrets; ops model API key and SMTP password set by CLI |
| Ports | Edge 8080 (load balancer target), edge management 8081, core 8000 (only reachable over localhost in the same task). Health paths: to be confirmed (see `docs/runbooks.md` and the target group in `ecs.tf`) |


### AWS services

ECS Fargate: API service (edge + core in one task, 2 to 4 tasks), worker service (1), one-off migrate task, ops-agent service; ECR (core, edge, ops-agent, immutable); RDS PostgreSQL 17; ElastiCache Redis 7.1; S3; ALB; WAFv2 web ACL (rate rule, three managed rule groups, upload-size rule in count mode) with logging; Secrets Manager; CloudWatch (log group `/<name>`, metric filter, alarms); SNS, SQS (alarm queue + DLQ); Cloud Map private DNS `api.<name>.internal`; Application Auto Scaling; GitHub OIDC deploy role. It uses **existing** VPC and subnets (variables `vpc_id`, `public_subnet_ids`, `private_subnet_ids`); it does not create a VPC.


### Deployment architecture

```
  Owner IP /32 --> WAF web ACL --> ALB --> ECS service "api" (2-4 tasks)
                                          +--------------------------------------+
                                          | edge :8080 (mgmt :8081) --localhost--> core :8000 |
                                          +----+---------+----------+-------------+
                                               |         |          |
              ECS service "worker" (1) --------+         v          v
                    |                         RDS Postgres 17    ElastiCache Redis 7.1
                    +-----> S3 files bucket   (pgvector)         (rate limit, TLS+auth)
  Bedrock via task role      CloudWatch Logs /<name>
  CloudWatch alarm --> SNS --> SQS queue --> ops-agent service (no inbound port) --> SMTP e-mail
                                              |  reads logs (role), api.<name>.internal health
```


### Terraform and CI path in the repo

| Path | What it is |
|---|---|
| `infra/aws/*.tf` | `network`, `ecs`, `database`, `cache`, `storage`, `iam`, `waf`, `autoscaling`, `alarms`, `ops_agent`, `deploy_role`, `variables`, `outputs`; `terraform.tfvars.example`; `localstack/harness.tf` |
| Variables | `region`, `name`, `vpc_id`, `public_subnet_ids`, `private_subnet_ids`, `allowed_cidrs`, `certificate_arn`, `core_image`, `edge_image`, `oidc_issuer`, `oidc_jwk_set_uri`, `oidc_audience`, `chat_model`, `db_instance_class`, `keep_data_on_destroy`, `api_min_tasks`, `api_max_tasks`, `api_requests_per_task_per_minute`, `cache_node_type`, `waf_requests_per_address_per_5m`, `github_repository`, `github_branch`, `create_github_oidc_provider`, `ops_agent_image`, `ops_agent_model`, `alert_email`, `alert_email_from`, `smtp_host`, `smtp_port`, `smtp_user` |
| Outputs | `url`, `files_bucket`, `log_group`, `migrate_command`, `deploy_role_arn`, `ecr_core`, `ecr_edge`, `ecr_ops_agent`, `waf_log_group`, `alarm_queue_url`, `ops_agent_secrets_to_set` |
| `.github/workflows/deploy.yml` | Manual, environment `aws`; needs variables `AWS_REGION`, `AWS_DEPLOY_ROLE_ARN`, `ECS_CLUSTER`, `NAME_PREFIX`, `ECR_CORE`, `ECR_EDGE`, `ECR_OPS_AGENT`, `MIGRATE_NETWORK` |
| `docs/adr/ADR-034`, `ADR-040` | Bedrock provider and AWS deployment; CloudWatch log shipping with Vector |


### IAM roles

- Task role (app): S3 bucket only, `bedrock:InvokeModel*`. Execution role: pull images, read the task secrets.
- Ops-agent task role: read and delete on its alarm queue, read the log group only. Ops-agent execution role: its two secrets.
- Deploy role: GitHub OIDC, one repository and one branch; ECR push, ECS update, run the migration, PassRole; cannot change infrastructure.


### Networking and security

- ALB limited to `allowed_cidrs`; HTTPS when `certificate_arn` is set. Tasks SG from the ALB; DB and cache SGs from the tasks; ops-agent SG may reach only ports 8000 and 8081 on the api tasks.
- WAF is **written, not applied**: per-address rate rule (5-minute window), AWS managed groups, upload-size rule in count mode, blocked requests logged with the authorization header redacted. False positives on uploads and the rate window need a real request test (known gap).
- Known gaps (README): tasks run in **public subnets with public IPs** to avoid a NAT gateway (production would use private subnets plus NAT or VPC endpoints); `EKA_EDGE_EPHEMERAL_KEY=true` regenerates the edge signing key on restart.


### Observability

- Every container logs to `/<name>`, stream `eka/<container>/<task id>`; only the agent role may read it.
- Alarms: `EkaHighErrorRate` and `EkaTargetDown` to SNS then SQS (the agent polls); watchdogs straight to e-mail (`EkaTriageReportFailed`, `EkaAlertDeliveryFailing`, `EkaAlertDeliveryDeadLetters`). Not mapped: `EkaSearchSlow`, `EkaEdgeCircuitOpen`, `EkaLlmFailoverBurst` (Prometheus only).
- Prometheus is not deployed on AWS; the agent's `promQuery` answers that and uses the alarm reason. Local stack: Prometheus, Grafana, Loki, Alertmanager under `monitoring/`.
- Confirm the SNS e-mail subscription from the inbox or watchdog alarms reach nobody.


### Estimated cost

Repo: roughly 80 to 120 USD a month, about 3 to 4 USD a day, before the P13/P14 additions (two task minimum, ElastiCache, WAF about 5 USD a month plus request fees, agent service). The README says re-estimate before applying. Bedrock tokens are extra.


### Deploy, record, destroy

```
cd infra/aws
cp terraform.tfvars.example terraform.tfvars     # git-ignored; vpc and subnet ids, images, oidc, alert_*
terraform init -backend-config=...               # encrypted remote backend: state holds secrets
terraform plan
# build and push the images to ECR first (the ops-agent image: docker build -f ops-agent/Dockerfile.aws .)
terraform apply
terraform output migrate_command                 # run once; then the api service can serve
terraform output ops_agent_secrets_to_set
aws secretsmanager put-secret-value --secret-id <NAME>/ops-agent-model-api-key --secret-string "..."
aws secretsmanager put-secret-value --secret-id <NAME>/ops-agent-smtp-password --secret-string "..."
aws ecs update-service --cluster <NAME> --service <NAME>-ops-agent --force-new-deployment
# Record: request log, WAF test, forced alarm timing, ECS task list, Cost Explorer number
terraform destroy                                # keep_data_on_destroy=false removes DB and bucket contents
```


### Pending real AWS

- PQ1.2.5 remainder: real `ecs register-task-definition` and deploy; real alarm timing (LocalStack drill done, E-45).
- D1.2.9: the whole apply, WAF behaviour, ops-agent on ECS, CI deploy role. D1.2.6: Entra or another hosted IdP.
- PQ1.2.6 and EKA-RM: live Bedrock and the 5 skipped real-model tests. CloudWatch log shipping (Vector) was tested on LocalStack only.
- Health check paths and region default: to be confirmed.


## 4.4 ops-agent


### What it needs

| Item | Detail |
|---|---|
| Runtime | Java; `Dockerfile` (`EXPOSE 8095`). Port variable `OPSAGENT_PORT` (default 8095). Health: `management.endpoints.web.exposure.include=health` (Actuator health; exact path `/actuator/health`) |
| Database | PostgreSQL (run rows with heartbeat, append-only `tool_audit`) |
| Model | Through ai-gateway only: `OPSAGENT_GATEWAY_URL`, `OPSAGENT_GATEWAY_TOKEN_URI`, `OPSAGENT_GATEWAY_CLIENT_SECRET`, `OPSAGENT_GATEWAY_READINESS`. It holds **no provider key** (mode `gateway`, default). `direct` mode is local-only |
| Identity | JWT resource server on the platform Keycloak realm: `OPSAGENT_JWT_ISSUER`, `OPSAGENT_JWT_AUDIENCE`, `OPSAGENT_JWT_JWK_SET_URI`; roles `OPS_ALERT_SENDER`, `OPS_RUN_VIEWER` |
| Tools (read-only) | `queryPrometheus` (`OPSAGENT_PROMETHEUS_URL`), `searchLogs`, `readRunbook` (`OPSAGENT_RUNBOOK`), `checkHealth` |
| Mail | `OPSAGENT_SMTP_HOST`, `OPSAGENT_SMTP_PORT` |
| Legacy | `OPSAGENT_LEGACY_WEBHOOK_ENABLED`, `OPSAGENT_WEBHOOK_TOKEN` (turn off in any shared environment) |


### AWS services

No Terraform exists in this repo (**to be confirmed** whether to add it here, or to run it from a platform-level root). Needed: an ECS Fargate service (or EKS pod using the existing NetworkPolicy), a Postgres database (shared RDS with a separate database is fine), Secrets Manager for the gateway client secret and DB password, SES for mail, a Prometheus-compatible endpoint and a log search for its tools. **Do not confuse** this repo (Alertmanager webhook agent) with the agent bundled in EKA (`infra/aws/ops_agent.tf`, polls an SQS alarm queue); they are different implementations.


### Deployment architecture

```
  Alertmanager --POST /alerts (OAuth2 client credentials, JWT)--> ops-agent :8095
        (or EKA path: CloudWatch alarm -> SNS -> SQS -> EKA's own agent)
                                              |
        +----------------+--------------------+------------------+-----------------+
        v                v                    v                  v                 v
   Keycloak token    ai-gateway :8080      Prometheus/Loki     Postgres          SMTP/SES
   + JWKS (aud       /api/v1/chat          (GET only, tools)   (runs, audit)     (summary mail)
   ops-agent)        + :9464 readiness
   Egress allowed to those only. No provider URL or key.
```


### Deployment path already in the repo

| Path | What it is |
|---|---|
| `deploy/compose.yaml`, `deploy/alertmanager.yml`, `deploy/alertmanager.record.yml` | Local stack and Alertmanager receiver config (bearer legacy token file) |
| `deploy/k8s/ops-agent-networkpolicy.yaml` | Egress to DNS, ai-gateway 8080 and 9464, Keycloak, Postgres, Prometheus/Loki, SMTP only; ingress only from Alertmanager. Needs a CNI that enforces NetworkPolicy; proven on kind with Calico (`docs/proof/networkpolicy-kind-calico-2026-11-19.md`). On the EKS VPC CNI enable network policy support (verify) |
| `platform/compose/int/alertmanager.oauth2.yml` | Alertmanager `http_config.oauth2` with client `ops-alertmanager-tenant-a` against the platform realm (E-59) |
| CI | `.github/workflows/ci.yml` (build and tests only; no deploy workflow, to be confirmed) |


### IAM and network

- On ECS: task role with no model permissions; execution role reads its secrets. If log search targets CloudWatch, a read-only logs policy on one log group (pattern from EKA `ops_agent.tf`).
- Security group equivalent of the NetworkPolicy: egress 8080/9464 to the gateway, 8080 (or 443) to Keycloak, 5432 to the DB, Prometheus/Loki ports, 587 to SMTP; ingress 8095 only from Alertmanager.
- An external SMTP host needs an `ipBlock` or SG rule instead of a namespace selector.


### Observability and cost

Run rows and `tool_audit` are in Postgres; the health endpoint feeds the ALB or service checks. Cost: one small Fargate task, about 0.02 USD per hour (estimate), plus the database and SES (mail volume is tiny).


### Deploy, record, destroy

```
# no Terraform in the repo (to be confirmed). Minimum steps on ECS, done by hand or by a new module:
# 1) push image: docker build -t <ECR>/ops-agent:<SHA> . ; docker push ...
# 2) secrets: OPSAGENT_DB_PASSWORD, OPSAGENT_GATEWAY_CLIENT_SECRET (Secrets Manager, by CLI)
# 3) service with env names from Appendix A; set OPSAGENT_LEGACY_WEBHOOK_ENABLED=false
# 4) record: forced alert -> one run row -> one e-mail; a tool call outside the allow-list is refused (403)
# 5) destroy with the rest of the stack
```


### Pending real AWS

- Any AWS deployment of this repo (no IaC; D1.2.9 mentions only EKA's agent). Real-cluster NetworkPolicy apply (platform README: 'still open'), ops-agent 403/429 mapping against the real gateway on real AWS.
- Real SMTP (D1.2.11 / PQ1.2.7).


## 4.5 rero

**Decision (Q3.7, E-32): CUT.** rero is an experiment that failed the frozen keep/cut rule (root cause 26/28 vs 28/28; criteria C1 to C3 fail, C4 to C6 pass). It is disabled by default in reconcile-ai (`RERO_ENABLED=false`; calls are refused with 409) and **needs no AWS**. It should not be deployed to AWS for the portfolio run.

| Item | Detail |
|---|---|
| Runtime | Python 3.12 service (`Dockerfile`, `uvicorn rero.app:create_app`, port 8080), SQLite file at `RERO_DB_PATH` (`/data/rero.db`) |
| Health | `/health/live`, `/health/ready` |
| reconcile-ai side | `RERO_ENABLED`, `RERO_BASE_URL`, `RERO_TOKEN_URI`, `RERO_TOKEN_SCOPE`, `RERO_MODEL_VIA_GATEWAY`, `RERO_RUN_TOKEN_KID`, `RERO_RUN_TOKEN_PRIVATE_KEY_PEM`, `RERO_RUN_TOKEN_PUBLIC_KEY_PEM` |
| Limits | v0 runs in the API process (no worker, queue or recovery); a restart marks RUNNING runs FAILED/RESTARTED; one-way self-check |
| Evidence | Contract C in `platform/contracts/rero/`; E-31 (fakes), E-32 (keep/cut) |

If the owner ever reverses the decision, treat it like another small Fargate service with an EFS or RDS-backed store (SQLite on ephemeral storage loses runs). That path is **to be confirmed** and not in scope.


# 5. Final integration deployment

Goal: run reconcile-ai, ai-gateway, EKA and ops-agent together on AWS for one short, evidenced session, then destroy. rero is excluded (CUT). Important honesty note: the repos' Terraform roots are **independent**. reconcile-ai and ai-gateway each create their own VPC, EKA expects an existing VPC, and ops-agent has no Terraform. A single shared network and Keycloak/ALB layer therefore needs a new platform-level root or small edits (**to be confirmed**; section 5.1 lists the options). The architecture below is the target, not something already applied.


## 5.1 Target AWS architecture

```
                        Owner IP /32 (and later: CloudFront/WAF if wanted)
                                         |
                              +----------v-----------+
                              |   ALB (HTTPS, ACM)   |  host/path rules (to be confirmed)
                              +--+------+------+-----+
         /reconcile              |      |      |   /keycloak (admin restricted)
       +-------------------------+  +---+---+  +----------------------+
       v                            v       v                         v
+--------------+          +-------------+ +-----------+        +-------------+
| reconcile-ai |--token-->|   Keycloak  | | EKA edge  |        |  ai-gateway |
| :8080  x2    |  client  |  (platform  | | :8080 -> core |    |  :8080/:9464|
|              |  creds   |   realm)    | |  :8000    |        |    x2       |
+--+---+---+---+          +------+------+ +-----+-----+        +--+----+-----+
   |   |   |                     ^   ^          |                 |    |
   |   |   +--knowledge lookup-->|---|----------+                 |    +--> Bedrock
   |   +------model calls (JWT aud ai-gateway)-------------------->+         (task role,
   |                             |   |                                       1-2 models)
   |      Alertmanager --oauth2--+   +--- JWKS ---+                          |
   |           |                                  |                          |
   |           v POST /alerts                     |   ops-agent :8095 --chat--> ai-gateway
   |      +-----------+  tools GET only: Prometheus/Loki, runbook, health   |
   |      | ops-agent |----> SES (SMTP) -> owner mailbox                     |
   |      +-----+-----+                                                      |
   v            v                                                           v
+----------------------- shared private subnets -----------------------------------------+
| RDS PostgreSQL (one instance, separate databases and roles per service)  | ElastiCache  |
| reconcile (pgvector) | gateway (ledger) | eka (pgvector) | ops-agent | keycloak          | Redis        |
+---------------------------------------------------------------------------------------+
  S3: reconcile anchor bucket (Object Lock) | EKA files | state    Secrets Manager / SSM | CloudWatch
```


### Options for the network layer (decision for the owner)

| Option | What it means | Trade-off |
|---|---|---|
| A. Keep four independent stacks, one VPC each | Apply each repo's Terraform as is; services talk over the public ALBs restricted to the owner's /32 | Closest to what exists and tested; no shared NAT saving; cross-service calls leave the VPC; EKA still needs a VPC (it takes `vpc_id`) |
| B. New platform root with a shared VPC | One VPC, one NAT, one ALB, shared RDS; call or copy the existing modules; EKA fits via `vpc_id` | Cheapest and cleanest, but new Terraform that has never run: to be confirmed and tested on LocalStack first |
| C. EKS with the Helm and Kustomize assets | Use ai-gateway Helm, reconcile-ai `k8s/`, ops-agent NetworkPolicy | Matches the existing k8s assets and NetworkPolicy; EKS control plane and nodes add hourly cost and setup time (verify) |

**Recommendation for a portfolio deploy-record-destroy: option B on ECS Fargate**, with option A as the fallback if time is short (see 5.2).


## 5.2 ECS Fargate versus EKS

| Criterion | ECS Fargate | EKS |
|---|---|---|
| Existing repo assets | Terraform for reconcile-ai, ai-gateway, EKA (task definitions, roles, services) | Helm (ai-gateway), Kustomize/KEDA/HPA (reconcile-ai), NetworkPolicy (ops-agent); none applied on EKS |
| Setup effort | Low: no cluster to manage | High: cluster, nodes or Fargate profiles, add-ons, ingress controller, IRSA |
| Fixed cost while up | No control-plane fee | Control plane billed per hour plus nodes (verify prices) |
| Network isolation | Security groups (matrix in 5.5) | NetworkPolicy needs an enforcing CNI; richer but more to set up |
| Autoscaling story | Application Auto Scaling on CPU/requests (EKA) | HPA and KEDA (reconcile-ai) on the back-log; stronger story, proven on kind only |
| Teardown | `terraform destroy`, few leftovers | More leftovers (load balancers from ingress, EBS volumes, ENIs) |

Recommendation: **ECS Fargate**. It matches three of the four repos' existing Terraform, is quicker to destroy and cheaper for a few hours. Use the Kubernetes assets as evidence of Kubernetes skill (already proven on kind) and only move to EKS if a role asks for it. Pairing: describe KEDA and NetworkPolicy as 'proven on kind, not on EKS'.


## 5.3 Identity: Keycloak, Cognito or Entra

| Choice | For | Against |
|---|---|---|
| Keycloak on Fargate (recommended) | The platform realm JSON already defines tenant clients, audience scopes (`aud-ai-gateway`, `aud-rero-api`), `tenant_id` claim, ops roles, PKCE console client; imports proven (E-52, E-59 to E-61); same issuer for all services | Needs its own container and database; no Terraform in the repos (to be confirmed); production hardening (HTTPS, admin lockdown) is on the owner; Keycloak 26.3 was used for the import test |
| Amazon Cognito | Managed, cheap at this scale; reconcile-ai's README names it as an example `oidc_issuer_uri`; client credentials via resource servers and scopes | The realm's claim shape (per-tenant `tenant_id`, audience mappers) would need re-modelling, likely with a pre-token-generation Lambda (verify); not tested in the repos |
| Microsoft Entra ID | Common in enterprises; D1.2.6 already tracks it (EKA) | Needs a tenant and app registrations; not tested; claim mapping differs; pending real tenant |

Recommendation: Keycloak for the integration run (it is the tested contract), with Cognito or Entra as a separately labelled variant (D1.2.6) once the integration is evidenced.


## 5.4 Datastores, cache and messaging

- **Postgres:** one RDS instance (db.t4g.micro) with a database and a role per service is the cheap choice. Each repo's Terraform creates its own instance today (reconcile-ai, ai-gateway, EKA), so a shared instance is part of option B. Keep separate databases and credentials; reconcile-ai needs the owner and app role split for row-level security, ai-gateway and EKA need pgvector (`vector` extension).
- **Redis:** ElastiCache is used by ai-gateway (two groups) and EKA (one). reconcile-ai's demo has none (set `SSE_FANOUT=redis` and the cache only if Redis is added; with two tasks and no Redis a client can miss events from the other task). One small shared group is possible; separate logical DB or key prefixes are to be confirmed.
- **Kafka/MSK:** the repos use Kafka optionally (reconcile-ai outbox `KAFKA_ENABLED=false`, ai-gateway outbox relay and aggregator). All AWS references leave MSK out for cost. **Do not deploy MSK**; keep the flags off. Rows wait in Postgres.
- **Secrets:** Secrets Manager for credentials (already how the three stacks inject them); SSM Parameter Store for non-secret config is acceptable (to be confirmed).
- **Mail:** SES, using its SMTP endpoint with the apps' existing SMTP settings (`OPSAGENT_SMTP_*`, `EKA_ALERT_SMTP_*`; reconcile-ai alerts through Alertmanager e-mail). New SES accounts are in a sandbox: verify the sender and the recipient addresses; SMTP credentials are separate from IAM keys (verify the current process). D1.2.11 / PQ1.2.7.


## 5.5 Service-to-service auth and routing

- **Client credentials through Keycloak:** reconcile-ai uses `svc-reconcile-tenant-a/b`; ops-agent uses `ops-agent-gateway`; Alertmanager uses `ops-alertmanager-tenant-a` (`http_config.oauth2`, secret from a file, never in config); ops viewers `ops-viewer-tenant-a/b`; the console uses `gateway-console` (public, PKCE S256). Services accept only their own audience (`ai-gateway`, `ops-agent`, EKA edge audience, `rero-api` unused).
- **Bedrock via the gateway only:** reconcile-ai and ops-agent call the gateway (`GATEWAY_ENABLED`, `OPSAGENT_MODEL_MODE=gateway`); only the gateway task role holds `bedrock:InvokeModel`. EKA currently calls Bedrock itself through its own task role (its `iam.tf`); routing EKA through the gateway is **to be confirmed**.
- **ops-agent holds no provider keys:** enforced by `GatewayModeConfigTest` and by the egress rules (network layer).
- **Secrets:** client secrets live in Secrets Manager and are injected at start; none in task definitions as plain environment values.


### Security group and NetworkPolicy matrix (ECS equivalent of the NetworkPolicy)

| From | To | Port | Purpose |
|---|---|---|---|
| Owner /32 | ALB | 443 (80 demo) | Only entry point |
| ALB | reconcile-ai, EKA edge, ai-gateway, Keycloak | 8080 | Targets (Keycloak port to be confirmed) |
| reconcile-ai | ai-gateway | 8080 | Chat via JWT (aud ai-gateway) |
| reconcile-ai | EKA edge | 8080 | Knowledge lookup (JWT, tenant) |
| reconcile-ai, ai-gateway, EKA, ops-agent | Keycloak | 8080 (to be confirmed) | Token endpoint and JWKS |
| ops-agent | ai-gateway | 8080, 9464 | Chat API and readiness |
| ops-agent | Prometheus/Loki (or CloudWatch) | 9090 / 3100 (to be confirmed) | Read-only tools |
| Alertmanager | ops-agent | 8095 | POST /alerts with oauth2 token (only ingress) |
| ops-agent, EKA agent, reconcile-ai, ai-gateway | SMTP / SES | 587 (verify) | Summary and alert mail |
| All services | RDS | 5432 | Own database only (separate credentials) |
| ai-gateway, EKA | ElastiCache | 6379 (TLS) | Budget, cache, rate limit |
| ai-gateway task role | Bedrock | 443 | Only Bedrock caller (plus EKA, see above) |
| ai-gateway, reconcile-ai | OpenAI (optional) | 443 via NAT | Embeddings (reconcile-ai always); chat optional |
| Everything else | Everything else | - | Denied by default |


### Alertmanager to ops-agent

Alertmanager posts to `POST /alerts` on ops-agent with an OAuth2 client-credentials token from the platform realm (E-59: a wrong secret gives no delivery; the legacy token disabled). Where Alertmanager runs on AWS is **to be confirmed** (no repo deploys one to AWS; options: a small Fargate task, or the CloudWatch to SNS to SQS path that EKA already has for its own agent).


## 5.6 Service dependency table and ports

| Service | Needs (hard) | Needs (optional) | Ports / health |
|---|---|---|---|
| Keycloak (platform realm) | Postgres (or dev store, to be confirmed) | - | Local 8190; container 8080 (to be confirmed) |
| ai-gateway | Postgres 16, Redis x2, Keycloak JWKS, Bedrock or OpenAI | Kafka (off), S3 export | 8080; 9464 health/metrics |
| EKA | Postgres 17 + pgvector, Redis, S3, OIDC, Bedrock | ops agent, WAF | Edge 8080 (mgmt 8081); core 8000 |
| reconcile-ai | Postgres 16 + pgvector, `OPENAI_API_KEY` (embeddings), Keycloak | Gateway, EKA, Redis, S3 anchoring, Kafka (off), RERO (off) | 8080; `/actuator/health/readiness` |
| ops-agent | Postgres, ai-gateway, Keycloak, SMTP | Prometheus, Loki | 8095; actuator health |
| Alertmanager | ops-agent, Keycloak token endpoint | - | to be confirmed |
| Local reference ports (platform Compose) | Keycloak 8190, EKA edge 8080, ai-gateway 8280, reconcile-ai 8085, reconcile Postgres 5433 |  |  |

Start order follows the dependencies: network and data, identity, ai-gateway, EKA, reconcile-ai, ops-agent and Alertmanager.


## 5.7 Ordered deployment runbook

Each phase ends with a verification gate. If a gate fails, stop spending: apply the rollback, fix offline, retry. Capture the evidence listed for the phase into a dated folder (for example `platform/docs/proof/aws-integration-<date>/`, to be confirmed).

| Phase | Steps | Verification gate | Rollback | Evidence |
|---|---|---|---|---|
| 0. Prerequisites | Account and billing (section 2), SSO login, state bucket, budget, images built and pushed with sha tags, owner IP /32, Bedrock model access, quotas, owner approves the cap | `sts get-caller-identity` not root; budget exists; model access granted; plan reviewed | Nothing created yet | Screenshot of budget; plan output |
| 1. Network and data | VPC, subnets, NAT, SGs, RDS (databases and roles), ElastiCache, S3 buckets, KMS, secrets shells | DB not public; SG matrix matches 5.5; databases reachable only from a task | `terraform destroy` of this root | Resource list, SG rules, plan counts |
| 2. Identity | Keycloak service, import `platform/keycloak/realm-platform.json`, set client secrets from Secrets Manager | Token for each client has expected `aud` and `tenant_id`; JWKS reachable from each service SG | Scale service to 0; redeploy previous task definition | Decoded claims (secrets removed), JWKS response |
| 3. ai-gateway | Apply stack or service, put OpenAI key if used, force deployment, route to Bedrock Nova model | 9464 readiness UP; one governed call returns a ledger row; budget denial test; 4 alarms OK | `ecs update-service --desired-count 0`; destroy stack | describe-services, target group health, ledger row, Bedrock token counts |
| 4. EKA | Run migrate task, start api and worker, ingest a small public document, search | Edge health; tenant B sees nothing of tenant A; WAF blocks a test pattern; alarm drill reaches the queue | Desired count 0; destroy | Request log, isolation result, WAF log, alarm timing |
| 5. reconcile-ai | Run migrations, deploy, set `GATEWAY_*` and `EKA_BASE_URL` values, run `scripts/demo-golden-path.ps1` | Golden path RESOLVED; audit chain valid; anchor object present (Object Lock) and `verify` call OK | Revert `GATEWAY_ENABLED=false` (falls back to direct); desired count 0 | Golden-path output, anchor S3 screenshot, p50/p95, cost per call |
| 6. ops-agent and alerts | Deploy ops-agent, point Alertmanager (oauth2), verify SES identities, fire a forced alert | One run row, tool audit rows, one e-mail received, no provider key in the task | Desired count 0; disable the alert route | Run id, e-mail screenshot (addresses masked), tool_audit rows |
| 7. Cost and evidence | Take Cost Explorer and ledger numbers; write the proof note and update the tracker/register | All gates recorded; cost within the batch cap | - | Proof note, register rows |
| 8. Destroy | Section 5.10 runbook | Nothing left; Cost Explorer next day flat | - | `terraform state list` empty, console check |


## 5.8 Evidence to capture per phase

- Always: date, region, commit shas, plan resource count, a screenshot or CLI output per gate, and the cost number.
- Never: secrets, tokens, account ids, personal e-mail addresses, `.env` contents. Mask them before saving.
- Where it goes: each repo's own `docs/proof/` (or `docs/evidence/phase11/aws/` for ai-gateway) plus a row in `platform/evidence/EVIDENCE_REGISTER.md`. Tracker rows to close: PQ1.2.6, Q4.6, D1.2.8, D1.2.9, PQ1.2.5, D1.2.10, D1.2.11 / PQ1.2.7, D1.2.6, GW-2, EKA-RM (as they are done).
- The AI assistant records the proof note and proposes register rows; the owner commits (git is read-only for the assistant).


## 5.9 Cost estimate for a few-hour run

> Estimate only; verify with the Pricing Calculator. Based on the resource list and the repo's own hourly figures.

| Component | Approx. per hour (USD) |
|---|---|
| NAT gateway (one, shared in option B) | 0.045 + data |
| ALB (one) | 0.023 + LCU |
| RDS db.t4g.micro (one shared) / three separate | 0.018 / 0.054 |
| Fargate: reconcile-ai x2, gateway x2 (+ADOT), EKA api x2 + worker, ops-agent, Keycloak | about 0.35 to 0.50 |
| ElastiCache (one to three small nodes) | about 0.02 to 0.05 (verify) |
| WAF, logs, KMS, secrets, Container Insights | about 0.02 to 0.05 |
| Total | about 0.6 to 1.0 per hour |
| 4-hour session incl. Bedrock tokens and logs | about 3 to 8 total (batch cap 12) |


## 5.10 Destroy runbook

1. Announce the end of the session; stop any load. Capture final screenshots and the cost-to-date.
2. Destroy in reverse order: ops-agent and Alertmanager, reconcile-ai, EKA, ai-gateway, Keycloak, then data and network. With separate roots: `terraform destroy` in each, confirm the prompt.
3. EKA: `keep_data_on_destroy = false` removes DB and bucket contents. reconcile-ai: the anchor bucket is GOVERNANCE with 1-day retention so it can be emptied; the state bucket remains.
4. Run the stray-resource checks in 3.5 (NAT, load balancers, RDS, ElastiCache, Elastic IPs, snapshots, log groups, ECR images).
5. Cost Explorer the next day and again after two days; write the final number into the proof note.
6. Revoke or let expire the SSO session; rotate any provider key that was pasted into a secret (OpenAI).


# 6. Order of execution and approval gates


## 6.1 Order (cheapest first)

1. **Account and billing setup (batch 0).** Free. Includes the SageMaker GPU quota request, which takes days.
2. **Bedrock first (batch 1):** smoke call, then ai-gateway live tool-calling runbook, reconcile-ai live 4D eval, EKA live Bedrock test. Tokens only (PQ1.2.6, GW-2, EKA-RM). No infrastructure to forget.
3. **S3 anchoring (batch 2):** one Object Lock bucket and KMS key, a few objects; enable `AUDIT_ANCHOR_ENABLED` against the real bucket and call the verify endpoint (D1.2.8, E-54). Destroy the same day.
4. **Individual stacks (batch 3):** reconcile-ai demo (best documented), then ai-gateway reference, then EKA. One at a time, destroyed between (Q4.6, D1.2.9, PQ1.2.5).
5. **Integration (batch 4):** option B on ECS Fargate, section 5. Real SMTP through SES (D1.2.11 / PQ1.2.7). Optional hosted IdP variant (D1.2.6).
6. **SageMaker last, only if worthwhile (batch 5, D1.2.10):** needs a real corpus and an evaluation harness; otherwise record 'skipped: RAG works' (the profile guidance is to skip LLM fine-tuning where RAG works).


## 6.2 Approval gates before any spend

| Gate | Question the owner answers | Where it applies |
|---|---|---|
| G1 | Is the account secured (root MFA, SSO, budget, alarm confirmed)? | Before batch 1 |
| G2 | Approve the cap and the model for this batch (USD figure from 3.7) | Before every batch |
| G3 | Approve `terraform apply` after reading the plan summary | Before each apply |
| G4 | Approve any paid API key use (OpenAI, Bedrock) | Before each live run |
| G5 | Confirm destroy and the stray-resource check | End of each batch |
| G6 | Approve raising the budget temporarily | Batches 4 and 5 |


## 6.3 What the AI assistant will and will not do

- **Will:** write and update documentation, runbooks and tests; run offline checks (`terraform fmt`, `validate`, offline `plan` without credentials; LocalStack and local Docker); prepare commands for the owner; propose evidence rows.
- **Will ask for approval before any spend:** any `apply`, any Bedrock, OpenAI or SageMaker call, any command that needs AWS credentials. It states the expected cost and the cap first.
- **Will not:** print or store secrets, tokens, account ids or `.env` contents; create access keys; run `terraform apply`/`destroy` against a real account unprompted; leave a stack running.
- **Will not run git writes:** no commit, push, tag, merge, rebase, reset, stash or add, and no GitHub changes. It gives the owner the exact commands instead. The owner commits and pushes.


# 7. Appendices


## Appendix A: environment variable names per service (names only)

> Names only, no values. Sources: each repo's `application.yml`, Terraform task definitions and Compose files. Secrets are marked (S) and belong in Secrets Manager.

| Service | Names |
|---|---|
| reconcile-ai: database | `DB_URL`, `DB_USER`, `DB_PASSWORD` (S), `DB_APP_USER`, `DB_APP_PASSWORD` (S) |
| reconcile-ai: models | `OPENAI_API_KEY` (S), `OPENAI_CHAT_MODEL`, `BEDROCK_CHAT_MODEL`, `AWS_REGION`, `OLLAMA_BASE_URL`, `OLLAMA_CHAT_MODEL`, `LLM_PROMPT_USD_PER_MILLION`, `LLM_COMPLETION_USD_PER_MILLION`, `AGENT_ENABLED`, `SUPERVISED_ENABLED` |
| reconcile-ai: auth and limits | `OIDC_ISSUER_URI`, `OIDC_AUDIENCE`, `JWT_PUBLIC_KEY`, `RATE_LIMIT_ENABLED`, `RATE_LIMIT_STORE`, `IDEMPOTENCY_ENABLED`, `MCP_SERVER_ENABLED`, `MCP_RATE_CAPACITY`, `MCP_RATE_PER_MINUTE`, `SWAGGER_ENABLED` |
| reconcile-ai: cache, SSE, Redis, Kafka | `REDIS_HOST`, `REDIS_PORT`, `CACHE_ENABLED`, `CACHE_L1_ENABLED`, `SSE_FANOUT`, `KAFKA_ENABLED`, `KAFKA_BOOTSTRAP`, `DIGEST_ENABLED` |
| reconcile-ai: audit anchoring | `AUDIT_ANCHOR_ENABLED`, `AUDIT_ANCHOR_KEY_ID`, `AUDIT_ANCHOR_PRIVATE_KEY` (S), `AUDIT_ANCHOR_PUBLIC_KEY`, `AUDIT_ANCHOR_S3_BUCKET`, `AUDIT_ANCHOR_S3_REGION`, `AUDIT_ANCHOR_S3_ENDPOINT`, `AUDIT_ANCHOR_S3_PATH_STYLE`, `AUDIT_ANCHOR_S3_CREATE_BUCKET`, `AUDIT_ANCHOR_S3_ACCESS_KEY` and `_SECRET_KEY` (local MinIO only, not for AWS: use the task role), `AUDIT_ANCHOR_LOCK_MODE`, `AUDIT_ANCHOR_RETENTION_DAYS` |
| reconcile-ai: integration | `GATEWAY_ENABLED`, `GATEWAY_BASE_URL`, `GATEWAY_TOKEN_URI`, `GATEWAY_TOKEN_SCOPE`, `GATEWAY_CLIENT_ID`, `GATEWAY_CLIENT_SECRET` (S), `KNOWLEDGE_ENABLED`, `EKA_BASE_URL`, `KNOWLEDGE_TOKEN_URI`, `KNOWLEDGE_TOKEN_SCOPE`, `KNOWLEDGE_FAIL_CLOSED`, `KNOWLEDGE_MIN_SCORE`, `KNOWLEDGE_RELEVANCE_FILTER`, `KNOWLEDGE_CATEGORY_MATCH`, `KNOWLEDGE_BREAK_SPECIFIC_QUERY`, `PII_NER_ENABLED`, `PII_NER_URL`, `PII_NER_FAIL_CLOSED`, `TRACING_ENABLED`, `TRACING_SAMPLING`, `OTLP_TRACES_ENDPOINT` |
| reconcile-ai: RERO (off) | `RERO_ENABLED`, `RERO_BASE_URL`, `RERO_TOKEN_URI`, `RERO_TOKEN_SCOPE`, `RERO_MODEL_VIA_GATEWAY`, `RERO_RUN_TOKEN_KID`, `RERO_RUN_TOKEN_PRIVATE_KEY_PEM` (S), `RERO_RUN_TOKEN_PUBLIC_KEY_PEM` |
| ai-gateway | `GATEWAY_DB_URL`, `GATEWAY_DB_USER`, `GATEWAY_DB_PASSWORD` (S), `GATEWAY_JWT_ISSUER`, `GATEWAY_JWT_JWK_SET_URI`, `GATEWAY_JWT_AUDIENCE`, `GATEWAY_JWT_PUBLIC_KEY_LOCATION`, `GATEWAY_ROUTING_MODELS`, `GATEWAY_BEDROCK_REGION`, `GATEWAY_BEDROCK_ENDPOINT`, `GATEWAY_REDIS_BUDGET_URL` (S), `GATEWAY_REDIS_CACHE_URL` (S), `GATEWAY_CACHE_KEY` (S), `GATEWAY_CAPTURE_KEY` (S), `GATEWAY_KAFKA_BOOTSTRAP_SERVERS`, `GATEWAY_OUTBOX_RELAY_ENABLED`, `GATEWAY_EGRESS_ALLOWED_HOSTS`, `GATEWAY_CONSOLE_ORIGINS`, `GATEWAY_EXPORT_ENABLED`, `GATEWAY_EXPORT_BUCKET`, `GATEWAY_EXPORT_REGION`, `GATEWAY_EXPORT_ENDPOINT`, `GATEWAY_EXPORT_PATH_STYLE`, `GATEWAY_EVAL_DRIFT_ENABLED`, `GATEWAY_EVAL_DRIFT_CRON`, `GATEWAY_EVAL_DRIFT_BASELINE`, `GATEWAY_TRACE_SAMPLING`, `GATEWAY_LOG_FORMAT`, `OPENAI_API_KEY` (S), `OPENAI_BASE_URL` |
| ai-gateway: usage-aggregator | `AGGREGATOR_PORT`, `AGGREGATOR_DB_URL`, `AGGREGATOR_DB_USER`, `AGGREGATOR_DB_PASSWORD` (S), `AGGREGATOR_KAFKA_BOOTSTRAP_SERVERS`, `AGGREGATOR_CONSUMER_ENABLED`, `AGGREGATOR_JWT_ISSUER`, `AGGREGATOR_JWT_AUDIENCE`, `AGGREGATOR_JWT_JWK_SET_URI`, `AGGREGATOR_ALERT_OWNER`, `AGGREGATOR_LOG_FORMAT` |
| EKA (AWS task definitions) | `EKA_ENVIRONMENT`, `EKA_AUTH_MODE`, `EKA_DATABASE_URL` (S), `EKA_STORAGE_BACKEND`, `EKA_S3_BUCKET`, `EKA_S3_REGION`, `EKA_CHAT_PROVIDER`, `EKA_CHAT_MODEL`, `EKA_BEDROCK_REGION`, `EKA_CHAT_API_KEY` (S, not used with Bedrock), `EKA_EDGE_CORE_URL`, `EKA_EDGE_EPHEMERAL_KEY`, `EKA_EDGE_OIDC_ISSUER`, `EKA_EDGE_OIDC_JWK_SET_URI`, `EKA_EDGE_OIDC_AUDIENCE`, `EKA_EDGE_PSEUDONYM_SECRET` (S), `EKA_EDGE_RATE_LIMIT_REDIS_URL` (S), `EKA_GATEWAY_JWKS_URL`, `EKA_ALERT_EMAIL_FROM`, `EKA_ALERT_EMAIL_TO`, `EKA_ALERT_SMTP_HOST`, `EKA_ALERT_SMTP_PORT`, `EKA_ALERT_SMTP_USER`, `EKA_ALERT_SMTP_PASSWORD` (S) |
| EKA ops agent (EKA repo) | `OPS_AGENT_ALARM_QUEUE_URL`, `OPS_AGENT_CLOUDWATCH_LOG_GROUP`, `OPS_AGENT_CORE_URL`, `OPS_AGENT_EDGE_MANAGEMENT_URL`, `OPS_AGENT_PROMETHEUS_URL`, `OPS_AGENT_RUNBOOK_FILE`, `OPS_AGENT_WEBHOOK_TOKEN` (S) |
| ops-agent (separate repo) | `OPSAGENT_PORT`, `OPSAGENT_DB_URL`, `OPSAGENT_DB_USER`, `OPSAGENT_DB_PASSWORD` (S), `OPSAGENT_MODEL_MODE`, `OPSAGENT_GATEWAY_URL`, `OPSAGENT_GATEWAY_TOKEN_URI`, `OPSAGENT_GATEWAY_CLIENT_SECRET` (S), `OPSAGENT_GATEWAY_READINESS`, `OPSAGENT_JWT_ISSUER`, `OPSAGENT_JWT_AUDIENCE`, `OPSAGENT_JWT_JWK_SET_URI`, `OPSAGENT_JWT_PUBLIC_KEY_LOCATION`, `OPSAGENT_LEGACY_WEBHOOK_ENABLED`, `OPSAGENT_LEGACY_TENANT`, `OPSAGENT_WEBHOOK_TOKEN` (S), `OPSAGENT_PROMETHEUS_URL`, `OPSAGENT_RUNBOOK`, `OPSAGENT_SMTP_HOST`, `OPSAGENT_SMTP_PORT`, `OPSAGENT_DASHBOARD_URL`, `OPSAGENT_INSTANCE_ID`, `OPSAGENT_LOG_FORMAT`, `OPSAGENT_LOG_DIR`, `OPSAGENT_MODEL`, `OPSAGENT_MODEL_BASE_URL` and `OPENAI_API_KEY` (direct mode, local only) |
| rero | `RERO_DB_PATH` plus the reconcile-ai side names above. Others: to be confirmed (see `rero/src`) |
| Local CI and tests only | `BEDROCK_LIVE`, `GATEWAY_BEDROCK_LIVE`, `EKA_TEST_REAL_MODEL` (live opt-in switches) |


## Appendix B: IAM policy snippets

The four snippets in section 2.9 (Bedrock invoke, S3 anchoring, Terraform applier, OIDC trust). Further patterns that already exist in the repos:

- Execution role secret read: `secretsmanager:GetSecretValue` on the named secret ARNs only (all three stacks).
- ECS deploy permissions: `ecr:GetAuthorizationToken`, ECR push actions on one repository, `ecs:UpdateService`, `ecs:DescribeServices` on one service, `ecs:RegisterTaskDefinition` and `ecs:DescribeTaskDefinition` on `*` (not resource-scopable), `iam:PassRole` on the two task roles.
- State access for the plan role: `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on the one state key and `s3:ListBucket` on the bucket (reconcile-ai `modules/ci`).
- Ops-agent task role (EKA): read and delete messages on one SQS queue; `logs:FilterLogEvents`-style read on one log group (see `ops_agent.tf`).


## Appendix C: command cheat sheet


### AWS CLI

```
aws sso login --profile <PROFILE>              aws sts get-caller-identity
aws ecs list-services --cluster <NAME>         aws ecs describe-services --cluster <NAME> --services <SVC>
aws ecs update-service --cluster <NAME> --service <SVC> --force-new-deployment
aws ecs update-service --cluster <NAME> --service <SVC> --desired-count 0     # stop spending on tasks
aws logs tail /<NAME> --follow
aws secretsmanager put-secret-value --secret-id <ID> --secret-string "..."
aws elbv2 describe-target-health --target-group-arn <ARN>
aws ecr get-login-password | docker login --username AWS --password-stdin \
  <ACCOUNT_ID>.dkr.ecr.<REGION>.amazonaws.com
aws ce get-cost-and-usage --time-period Start=<YYYY-MM-DD>,End=<YYYY-MM-DD> --granularity DAILY \
  --metrics UnblendedCost --group-by Type=DIMENSION,Key=SERVICE
```


### Terraform

```
terraform fmt -check -recursive              terraform init -backend=false && terraform validate
terraform init -backend-config=backend.hcl   terraform plan -out=tfplan        terraform apply tfplan
terraform test                               terraform state list              terraform output
terraform destroy                            terraform apply -target=module.app.aws_ecr_repository.this
```


### Helm and kubectl (kind or EKS)

```
helm template ai-gateway deploy/helm/ai-gateway -f values.yaml     # render offline
helm install ai-gateway deploy/helm/ai-gateway -n ai-gateway --create-namespace
kubectl apply -k k8s/overlays/kind                  kubectl -n reconcile rollout status deploy/reconcile-ai
kubectl -n reconcile get hpa reconcile-ai -w        kubectl -n <NS> logs deploy/<NAME> --tail=100
kubectl apply -f deploy/k8s/ops-agent-networkpolicy.yaml   # needs an enforcing CNI
```


### Local checks (free)

```
docker run -d --name reconcile-localstack -p 4566:4566 \
  -e SERVICES=ec2,s3,kms,secretsmanager,iam,sts,logs localstack/localstack:4.9
cd infra/terraform/envs/localstack && terraform init && terraform apply -auto-approve && terraform plan
bash scripts/golden/up.sh            # platform stack (PAID model calls: approval needed)
```


## Appendix D: glossary

| Term | Meaning |
|---|---|
| ALB | Application Load Balancer: HTTP(S) entry point; billed per hour plus usage |
| Fargate / ECS | Serverless containers and the service that schedules them |
| NAT gateway | Lets private subnets reach the internet; billed per hour plus data |
| OIDC (GitHub) | GitHub issues a short-lived identity token that AWS trusts to assume a role; no stored keys |
| IAM Identity Center / SSO | Central sign-in that issues short-lived AWS credentials |
| Object Lock | S3 write-once retention; GOVERNANCE can be bypassed by privileged users, COMPLIANCE cannot |
| Bedrock / Converse | AWS managed model service and its common chat API |
| Inference profile | Cross-region routing wrapper for some Bedrock models |
| pgvector | Postgres extension for vector search |
| KEDA / HPA | Kubernetes event-driven and CPU autoscaling |
| EMF / ADOT | CloudWatch embedded metric format / AWS distro of OpenTelemetry |
| Deploy-record-destroy | Create, collect evidence, tear down in one session |


## Appendix E: troubleshooting

| Symptom | Likely cause | Action |
|---|---|---|
| `ExpiredToken` or `Unable to locate credentials` | SSO session expired | `aws sso login`; check `AWS_PROFILE` |
| Bedrock `AccessDeniedException` | Model access not granted in that region, or IAM lacks `bedrock:InvokeModel` on the ARN | Check region, model id, ARN (and inference profile ARN) |
| Bedrock `ThrottlingException` | Low default quota | Lower concurrency; request a quota increase; reconcile-ai retries throttles |
| ECS service stuck at 0 running | No image with that tag in ECR, or missing secret value | Push image; `put-secret-value`; `--force-new-deployment`; read the stopped task reason |
| Target group unhealthy | Wrong health path or port (gateway uses 9464) | Check the target group path and port; security group from ALB |
| Cannot reach ALB | Owner IP changed | Update `allowed_cidrs` and apply |
| `terraform destroy` fails on S3 | Object Lock COMPLIANCE or versions remain | Use GOVERNANCE for demos; empty versions; wait for retention |
| OIDC provider already exists | One GitHub provider per account | `create_oidc_provider=false` (reconcile-ai) or `create_github_oidc_provider=false` (EKA) |
| CI `Not authorized to perform sts:AssumeRoleWithWebIdentity` | Trust `sub` does not match repo/branch/environment | Compare the token subject with the role trust policy |
| Gateway alarm `GatewayOutboxLag` fires | Outbox relay is off, no Kafka | Expected in the reference deployment |
| SES mail not delivered | Sandbox: unverified sender or recipient | Verify identities or request production access |
| Unexpected charges | NAT, ALB, RDS left running | Section 3.5; Cost Explorer by Service |


## Appendix F: links to repo docs and evidence IDs

| Topic | Where |
|---|---|
| Tracker and register | `platform/docs/STATUS_TRACKER.md`, `platform/evidence/EVIDENCE_REGISTER.md`, `platform/docs/testing/FEATURE_TESTING_GUIDE.md` (section P10: Q4.6) |
| reconcile-ai AWS | `reconcile-ai/infra/README.md`; E-54 (anchoring), E-55 (alerts), E-56 (Bedrock), E-57 (Terraform); `docs/proof/4e-localstack-apply-2026-11-10.md`, `4d-bedrock-fake-eval-2026-11-10.md`, `4c-outage-drill-2026-11-10.md`; `k8s/README.md`; `docs/proof/pq1-2-1-keda-kind-2026-11-19.md` |
| ai-gateway AWS | `infra/terraform/README.md`; `docs/evidence/phase11/`; `docs/evidence/phase14/sagemaker-plan.txt`; `docs/runbooks/bedrock-tool-calling-live.md`; `docs/RUNBOOK.md`; `deploy/helm/ai-gateway/README.md`; E-48, E-50, E-62 |
| EKA AWS | `infra/aws/README.md`; `docs/runbooks.md`; ADR-033, ADR-034, ADR-040; E-45 (LocalStack drill) |
| ops-agent | `README.md`; `docs/adr/0001-0003`; `docs/proof/networkpolicy-kind-calico-2026-11-19.md`; E-49, E-51, E-53, E-59 |
| rero | `rero/README.md`; `reconcile-ai/docs/adr/ADR-Q3-rero-integration.md`, `RERO_EVALUATION_RULE.md`; E-31, E-32 |
| Identity | `platform/keycloak/realm-platform.json`; E-52, E-59, E-60, E-61; `platform/docs/proof/int-2-3-gw-1-login-2026-11-19.md` |
| Contracts | `platform/contracts/` (gateway tool-calling v1, rero Contract C) |


## Appendix G: items marked to be confirmed

- EKA default region and the health-check paths of the edge and core.
- Whether each Terraform root applies `project` and `env` tags (`default_tags`).
- Keycloak on AWS: no IaC in the repos; container port and database.
- ops-agent on AWS: no IaC; Alertmanager hosting on AWS; log and Prometheus source on AWS.
- Shared-VPC platform root (option B): not written; EKA via `vpc_id` is supported.
- Routing EKA's Bedrock calls through the gateway; shared Redis layout.
- ai-gateway console and usage-aggregator hosting; Container Insights for reconcile-ai.
- Current Bedrock model-access console flow and exact model availability per region; all prices and free-tier terms.
- rero on AWS (cut; not planned).

