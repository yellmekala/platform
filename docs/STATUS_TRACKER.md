# Platform status tracker

One view of what is built, what still needs feature testing, and what is not started, across the four repos.
Stages and IDs follow `docs/IMPLEMENTATION_PLAN.md`; evidence IDs (E-xx, S-x) are rows in
`evidence/EVIDENCE_REGISTER.md`. A feature is **Done** only when it has a register row.

- **Repos:** paths come from `.env` (`RECONCILE_AI_DIR`, `EKA_DIR`, `GATEWAY_DIR`). No submodules.
- **Live repo state:** run `scripts/check-repos.sh` (branch, head, ahead/behind, uncommitted files, facts file).
- **Last updated:** 2026-11-17, against reconcile-ai `c489803`, ai-gateway `4e05659`, EKA `3ae3100`, platform `0c3852f`.

Status values: **Done** (evidence recorded) · **Built, untested** (code exists, feature test or register row missing) ·
**In progress** · **Not started** · **Optional** · **Cut**.

## Summary

| Stage | Goal | Status |
|---|---|---|
| Q0 | Docs and claims match evidence; identity proven | Done |
| Q1 | reconcile-ai uses tenant-isolated EKA knowledge safely | **Not started** |
| Q2 | reconcile-ai model path through ai-gateway | Done (register rows for the last 3 commits missing) |
| Q3 | RERO experiment, keep or cut | Optional; rule fixed (`c489803`) |
| Q4 | Compose demo, evaluation, docs | Not started (except reconcile-ai's own eval) |

## Q0: establish the truth

| ID | Feature | Repo | Status | Evidence |
|---|---|---|---|---|
| Q0.0 | Platform repo skeleton | platform | Done | repo, CI |
| Q0.1–Q0.4 | Facts files and doc corrections | all | Done | E-01 to E-06, `check-repos.sh` |
| Q0.5 | Evidence register | platform | Done | register v1.10 |
| Q0.7 | ai-gateway capability inventory | ai-gateway | Done | E-07 to E-12 |
| S-1 | One realm, per-tenant clients, audience per service | platform | Done | S-1 |
| S-2 | Service identity reaches EKA, owner isolation kept | platform, EKA | Done | S-2 |
| S-3 | Gateway records usage against the token's tenant | platform, ai-gateway | Done | S-3 |

## Q1: EKA knowledge integration (reconcile-ai, configuration only in EKA)

| ID | Feature | Repo | Status | Feature test that proves it |
|---|---|---|---|---|
| Q1.1 | Platform realm use, tenant-id validation, `ServiceTokenProvider` | reconcile-ai | Not started | Cache, refresh and typed-failure tests; secrets only from the environment |
| Q1.2 | `KnowledgeSearchPort`, `EkaKnowledgeClient` (timeouts, breaker) | reconcile-ai | Not started | Stub contract test from EKA `openapi.json`, every error row |
| Q1.3 | Query masking, returned-hit screening | reconcile-ai | Not started | IBAN masked on the wire; suspect hit dropped, content not logged |
| Q1.4 | Outcomes `ok`/`empty`/`unavailable`/`rejected`; `KNOWLEDGE_FAIL_CLOSED` | reconcile-ai | Not started | One test per outcome and per flag value |
| Q1.5 | `searchKnowledge` tool, admin document endpoints | reconcile-ai | Not started, **design open** | Roles, audit, cross-tenant 404, no-EKA-chat architecture test. Open: agent modes are refused while the gateway route is on (`MODE_NOT_GOVERNED`), so knowledge needs a single-call path or a governed agent path |
| Q1.6 | Compose `core` profile, real EKA tenant A/B isolation | platform | Not started | **Blocking:** tenant B sees nothing of tenant A on real edge and core |
| Q1.7 | Rate limit under 10 concurrent investigations | platform | Not started | Result recorded, not a capacity claim |

## Q2: reconcile-ai through ai-gateway

| ID | Feature | Repo | Status | Evidence |
|---|---|---|---|---|
| Q2.1 | `GatewayChatPort`, service token, key `recon:<jobId>:<step>:<attempt>` | reconcile-ai | Done | E-17 |
| Q2.2 | Gateway error matrix to typed job failures | reconcile-ai | Done | E-17, E-18 |
| Q2.3 | Unknown outcome: one request, job flagged, re-run blocked until reconciled | reconcile-ai | Done | E-18 |
| Q2.4 | `gateway_call` ledger correlation | reconcile-ai | Done | E-19 |
| Q2.5 | Sensitive-data policy, masking on the wire | reconcile-ai | Done | E-19 |
| Q2.6 | Budget policy | reconcile-ai | Done | E-19 |
| Q2.7 | Opt-in real gateway and live-provider runs | reconcile-ai | Done (stub provider); live run needs approval | E-20 |
| Q2.x | Reconcile reads the gateway ledger; `GET /investigations/{id}/gateway-calls` | reconcile-ai | **Built, needs register row** | `GatewayReconcileLedgerIT` (`e15a7e1`) |
| Q2.x | Per-tenant gateway clients, token `tenant_id` must match the job | reconcile-ai | **Built, needs register row** | `TenantGatewayTokensTest`, `GatewayPerTenantCredentialsIT` (`e15a7e1`) |
| Q2.x | Shared Redis rate limit; queue gauges; KEDA overlay | reconcile-ai | **Built, needs register row** | `RedisTokenBucketRateLimiterIT`, `SharedRateLimitIT`, `InvestigationQueueMetricsTest`, kubeconform (`e15a7e1`) |
| Q2.x | Review fixes: ungoverned modes refused, late result after recovery discarded, typed token failure | reconcile-ai | **Built, needs register row** | `GatewayReviewFixesIT` (`d0da196`); full build 125 unit / 184 IT |
| Gate | Q2 review gate and RERO evaluation rule | reconcile-ai | Done, needs register row | `docs/adr/RERO_EVALUATION_RULE.md` (`c489803`) |

## Q3: RERO (optional, conditional)

| ID | Feature | Repo | Status |
|---|---|---|---|
| Q3.1 | Schemas, FastAPI skeleton, config validation, CI | rero (new, sibling of reconcile-ai) | Not started |
| Q3.2 | Service JWT (platform Keycloak), run-token check, internal read-only API, RLS scope | reconcile-ai, rero | Not started |
| Q3.3 | Idempotent run persistence, TTL purge | rero | Not started |
| Q3.4 | Fixed graph, fake model, atomic tool budget | rero | Not started |
| Q3.5 | Citation validation, one-way self-check | reconcile-ai, rero | Not started |
| Q3.6 | Optional gateway adapter | rero | Not started |
| Q3.7 | Evaluate under the fixed rule; keep or cut | reconcile-ai | Not started; needs paid-run approval |

## Q4: portfolio evidence and demo

| ID | Feature | Repo | Status | Feature test |
|---|---|---|---|---|
| Q4.1 | Console: knowledge state, gateway execution metadata, reconcile screen | reconcile-ai `ui/` | Not started | Karma specs |
| Q4.2 | Compose golden path (Q1 + Q2; RERO optional profile) | platform | Not started | Golden-path IT on the full stack |
| Q4.3 | Evaluation report: counts, intervals, failures, limits | reconcile-ai, platform | Partial: reconcile-ai single/agent/supervised runs exist (E-10) | Needs runs on the integrated path |
| Q4.4 | README and architecture diagram, every claim mapped | platform | Not started | Claim-to-register check |
| Q4.5 | Two demos: golden path, deliberate failure | platform | Not started | Scripts exit 0 on a clean stack |
| Q4.6 | Optional AWS deploy-record-destroy | platform | Optional | Needs credentials and cost approval |

## Adjacent repo: ops-agent (outside the Q0-Q4 stages)

Incident-triage agent for the ai-gateway stack (`OPS_AGENT_DIR`; ai-gateway ADR-18). Alertmanager webhook, four
read-only audited tools, run guardrails, triage email. It calls OpenAI directly, by design: the gateway has no tool
calling. The plan keeps it separate ("no merge of the two incident agents").

| Item | Status |
|---|---|
| Webhook intake, read-only tools, audit, guardrails, email (`4d4aeaa`) | Built; needs a register row |
| End-to-end run against the gateway demo stack (alert fires, email arrives) | Not recorded; a live model call needs paid-run approval |

## Housekeeping

| Item | Repo | Status |
|---|---|---|
| Register rows for `e15a7e1`, `d0da196`, `c489803` | platform | Open |
| README / `PLATFORM_FACTS.md` test counts to 125 unit / 184 IT | reconcile-ai | Open |
| KEDA section in `k8s/README.md` | reconcile-ai | Open |
| ai-gateway is 3 commits ahead of `origin/main` (unpushed) | ai-gateway | Open: your push |
| `D:\Dev\reconcile-ai` is an older second clone with one unpushed commit (`0b04370`) | reconcile-ai | Decide: drop or review; source of truth is the `ReconcileAI_Phase1` checkout |
