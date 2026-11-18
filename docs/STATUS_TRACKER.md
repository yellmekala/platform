# Platform status tracker

One view of what is built, what still needs feature testing, and what is not started, across the four repos.
Stages and IDs follow `docs/IMPLEMENTATION_PLAN.md`; evidence IDs (E-xx, S-x) are rows in
`evidence/EVIDENCE_REGISTER.md`. A feature is **Done** only when it has a register row.

- **Repos:** paths come from `.env` (`RECONCILE_AI_DIR`, `EKA_DIR`, `GATEWAY_DIR`). No submodules.
- **Live repo state:** run `scripts/check-repos.sh` (branch, head, ahead/behind, uncommitted files, facts file).
- **Last updated:** 2026-11-18 (local runs of Q1.6, Q1.7, Q2.7, Q4.2, Q4.3, Q4.5, all uncommitted), against reconcile-ai `c489803`, ai-gateway `4e05659`, EKA `3ae3100`, platform `0c3852f`.

Status values: **Done** (evidence recorded) · **Built, untested** (code exists, feature test or register row missing) ·
**In progress** · **Not started** · **Optional** · **Cut**.

## Summary

| Stage | Goal | Status |
|---|---|---|
| Q0 | Docs and claims match evidence; identity proven | Done |
| Q1 | reconcile-ai uses tenant-isolated EKA knowledge safely | Q1.1–Q1.5 built (CI pending); **Q1.6 and Q1.7 Done (local run 2026-11-18, E-26)** |
| Q2 | reconcile-ai model path through ai-gateway | Done (E-17 to E-23; live provider run E-27) |
| Q3 | RERO experiment, keep or cut | **Q3.1 to Q3.6 built on fakes, CI green (2026-11-18, E-31)**; **Q3.7 done 2026-11-18: CUT** (C1, C2, C3 fail; E-32); RERO stays disabled by default; rule frozen at `c489803` |
| Q4 | Compose demo, evaluation, docs | **Done except optional Q4.6**: Q4.1 built; Q4.2, Q4.3, Q4.5 done locally (E-28, E-29, E-30); Q4.4 done (claim map); Q4.6 moved to final phase (LocalStack proof only; real AWS pending credentials) |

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
| Q1.1 | Platform realm use, tenant-id validation, `ServiceTokenProvider` | reconcile-ai | Built, CI pending (local 166/193 green): `TenantServiceTokensTest` (12) | Cache, refresh and typed-failure tests; secrets only from the environment |
| Q1.2 | `KnowledgeSearchPort`, `EkaKnowledgeClient` (timeouts, breaker) | reconcile-ai | Built, CI pending (local 166/193 green): `EkaKnowledgeClientTest` (15) | Stub contract test from EKA `openapi.json`, every error row |
| Q1.3 | Query masking, returned-hit screening | reconcile-ai | Built, CI pending (local 166/193 green): `EkaKnowledgeClientTest`, `InvestigationKnowledgeQueryTest` (3) | IBAN masked on the wire; suspect hit dropped, content not logged |
| Q1.4 | Outcomes `ok`/`empty`/`unavailable`/`rejected`; `KNOWLEDGE_FAIL_CLOSED` | reconcile-ai | Built, CI pending (local 166/193 green): `KnowledgeResultTest` (4), `KnowledgeOutcomeIT` (7), `KnowledgeFailClosedIT` (2) | One test per outcome and per flag value |
| Q1.5 | Knowledge pre-step on the single-call path, admin document endpoints | reconcile-ai | Built, CI pending (local 166/193 green): pre-step per the ADR (`KnowledgeNeverCitedTest` (4), `KnowledgeArchitectureTest` (3), `KnowledgeOutcomeIT`). Admin document endpoints are **not built, by decision** (procedures are managed in EKA directly) | Roles, audit, cross-tenant 404, no-EKA-chat architecture test. Decision: knowledge is a deterministic pre-step (the service retrieves from EKA, masks, screens, and passes the hits as evidence to the one governed call). No agent tool on the governed path (agent modes are refused while the gateway route is on). Fail-open by default (`KNOWLEDGE_FAIL_CLOSED=false`), outcome recorded, never auto-resolved. ADR: `reconcile-ai/docs/adr/ADR-Q1-knowledge-prestep.md` |
| Q1.6 | Compose `core` profile, real EKA tenant A/B isolation | platform | **Done (local run 2026-11-18, E-26)**: `RealEkaIsolationIT` (tag `eka`) 3/3 passed against the EKA `3ae3100` edge and the platform realm; opt-in, excluded from CI. Runbook: `reconcile-ai/docs/proof/q1-6-eka-isolation-runbook.md` | **Blocking, passed:** tenant B got EMPTY on tenant A's exact marker text, 404 on its document id, and the listing did not contain it |
| Q1.7 | Rate limit under 10 concurrent investigations | platform | **Done (local run 2026-11-18, E-26)**: 10 concurrent lookups for tenant-a all OK; 199 to 380 ms | Result recorded, one run on one laptop, not a capacity claim |

## Q2: reconcile-ai through ai-gateway

| ID | Feature | Repo | Status | Evidence |
|---|---|---|---|---|
| Q2.1 | `GatewayChatPort`, service token, key `recon:<jobId>:<step>:<attempt>` | reconcile-ai | Done | E-17 |
| Q2.2 | Gateway error matrix to typed job failures | reconcile-ai | Done | E-17, E-18 |
| Q2.3 | Unknown outcome: one request, job flagged, re-run blocked until reconciled | reconcile-ai | Done | E-18 |
| Q2.4 | `gateway_call` ledger correlation | reconcile-ai | Done | E-19 |
| Q2.5 | Sensitive-data policy, masking on the wire | reconcile-ai | Done | E-19 |
| Q2.6 | Budget policy | reconcile-ai | Done | E-19 |
| Q2.7 | Opt-in real gateway and live-provider runs | reconcile-ai | Done (stub provider run; **live provider run 2026-11-18 passed**, one job, ledger cost 0.00017445 USD) | E-20, E-27 |
| Q2.x | Reconcile reads the gateway ledger; `GET /investigations/{id}/gateway-calls` | reconcile-ai | Done | E-21 (`GatewayReconcileLedgerIT`, `e15a7e1`) |
| Q2.x | Per-tenant gateway clients, token `tenant_id` must match the job | reconcile-ai | Done | E-21 (`TenantGatewayTokensTest`, `GatewayPerTenantCredentialsIT`) |
| Q2.x | Shared Redis rate limit; queue gauges; KEDA overlay | reconcile-ai | Done | E-21 (`RedisTokenBucketRateLimiterIT`, `SharedRateLimitIT`, `InvestigationQueueMetricsTest`, kubeconform) |
| Q2.x | Review fixes: ungoverned modes refused, late result after recovery discarded, typed token failure | reconcile-ai | Done | E-22 (`GatewayReviewFixesIT`, `d0da196`); full build 125 unit / 184 IT |
| Gate | Q2 review gate and RERO evaluation rule | reconcile-ai | Done | E-23 (`docs/adr/RERO_EVALUATION_RULE.md`, `c489803`) |

## Q3: RERO (optional, conditional)

Deferred until after Q4 (platform integration first); rule frozen at `c489803`.

| ID | Feature | Repo | Status |
|---|---|---|---|
| Q3.1 | Schemas, FastAPI skeleton, config validation, CI | rero (new, sibling of reconcile-ai) | **Done, CI green (2026-11-18, E-31)**: Contract C + 7 schemas/25 examples; FastAPI skeleton, fail-fast config, probes, Dockerfile and CI file (not yet run on GitHub). rero: 143 tests green |
| Q3.2 | Service JWT (platform Keycloak), run-token check, internal read-only API, RLS scope | reconcile-ai, rero | **Done, CI green (2026-11-18, E-31)**: ES256 run token, internal read-only chain, atomic tool budget (V16). `RunTokenIT` (15), `InternalApiReadOnlyTest`, `ReroToolBudgetConcurrencyIT` |
| Q3.3 | Idempotent run persistence, TTL purge | rero | **Done, CI green (2026-11-18, E-31)**: idempotent runs, canonical hash excludes tokens, no tokens/prompts/payloads stored, TTL purge, restart = FAILED/RESTARTED |
| Q3.4 | Fixed graph, fake model, atomic tool budget | rero | **Done, CI green (2026-11-18, E-31)**: LangGraph fixed linear graph, fake model, local tool budget and deadline, citation checks |
| Q3.5 | Citation validation, one-way self-check | reconcile-ai, rero | **Done, CI green (2026-11-18, E-31)**: RERO mode (off by default), poll, citation subset check, CHALLENGE → manual review, no resolve/write path (`ReroInvestigationIT` 13, `ReroArchitectureTest`). reconcile-ai 197 unit / 224 IT green |
| Q3.6 | Optional gateway adapter | rero | **Done, CI green (2026-11-18, E-31)**: gateway adapter against a fake gateway; unknown outcome = exactly one request, no retry |
| Q3.7 | Evaluate under the fixed rule; keep or cut | reconcile-ai | **Done 2026-11-18 (E-32): CUT.** Primary 28: root cause 28/28 baseline vs 26/28 RERO (McNemar p = 0.50), one wrong cause to L1 (HRD-002), recall 24/24 vs 23/24; cost 1.34x, p95 0.84x, budget/idempotency pass. RERO stays off by default. Spend 0.0145 USD |

## Q4: portfolio evidence and demo

| ID | Feature | Repo | Status | Feature test |
|---|---|---|---|---|
| Q4.1 | Console: knowledge state, gateway execution metadata, reconcile screen | reconcile-ai `ui/` | **Built** (uncommitted): knowledge outcome badge with degraded warning, unknown-outcome warning with reconcile form (APPROVER_L2/SRE_ADMIN), gateway-calls table. Limit: no "latest job for a break" endpoint, so only a job started in the session is shown | Karma 24/24 (was 17) |
| Q4.2 | Compose golden path (Q1 + Q2; RERO optional profile) | platform | **Done local (2026-11-18, E-28)**: `scripts/golden/up.sh` + `golden-path.ps1`; paid (gpt-4o-mini via the gateway). Found and fixed a card-masking gap | Both demos resolved, audit chain valid |
| Q4.3 | Evaluation report: counts, intervals, failures, limits | reconcile-ai, platform | **Done for the 28-case run (2026-11-18, E-29)**: root cause 27/28 both; route 19/28 integrated vs 24/28 baseline, all five differences cautious. Ablation (E-30, gateway on, knowledge off) returned 24/28 = baseline, so the drop is attributable to the knowledge pre-step on this corpus, not the gateway; next step (relevance threshold) not done; n=28, not significant (exact p = 0.375) | Counts reported, no intervals |
| Q4.4 | README and architecture diagram, every claim mapped | platform | **Done (2026-11-18)**: 23 claims checked against the register and proof docs; 5 stale statements fixed, 1 unbacked (24 UI specs, no register row) labelled. Claim map: [`docs/proof/q4-4-claim-map-2026-11-18.md`](proof/q4-4-claim-map-2026-11-18.md) | Claim-to-register check passed |
| Q4.5 | Two demos: golden path, deliberate failure | platform | **Done local (2026-11-18, E-28)**: happy path and `-EkaDown` | Both demos passed; not run on a clean-stack CI |
| Q4.6 | Optional AWS deploy-record-destroy | platform | **Moved to the final phase, pending real AWS credentials (2026-11-18).** Fake-AWS proof exists: reconcile-ai CI job `terraform apply + destroy against LocalStack` green on `ci` #56 (`67c4f14`), plus `terraform fmt/validate/test/tflint/checkov`. Real deploy-record-destroy via `deploy-aws.yml` not run: no AWS account credentials yet, and cloud spend needs approval | Real run with credentials, cost recorded, destroy confirmed |

## Adjacent repo: ops-agent (outside the Q0-Q4 stages)

Incident-triage agent for the ai-gateway stack (`OPS_AGENT_DIR`; ai-gateway ADR-18). Alertmanager webhook, four
read-only audited tools, run guardrails, triage email. It calls OpenAI directly, by design: the gateway has no tool
calling. The plan keeps it separate ("no merge of the two incident agents").

| Item | Status |
|---|---|
| Webhook intake, read-only tools, audit, guardrails, email (`4d4aeaa`) | Done (E-24); scripted-model tests, one fixture live run in ops-agent `docs/evidence/live-triage.md` |
| End-to-end run against the gateway demo stack (alert fires, email arrives) | Not recorded; a live model call needs paid-run approval |

## Final phase

| Item | Repo | Status |
|---|---|---|
| Extend README "Test evidence" tables and `FEATURE_TESTING_GUIDE.md` to all features in all repos (reconcile-ai Phase 1-5 features, ai-gateway, EKA, ops-agent, rero), each with test method, result and register link | all | Pending (reconcile-ai, rero and platform cover the 2026-11-16 to 2026-11-18 features, first draft 2026-11-18) |
| Q4.6 AWS deploy-record-destroy | platform, reconcile-ai | Pending real AWS credentials (LocalStack proof only); cloud spend needs approval |
| Q3.7 RERO keep/cut evaluation | reconcile-ai, rero | Done (CUT, E-32); README rows and all three guides updated |

## Housekeeping

| Item | Repo | Status |
|---|---|---|
| Register rows for `e15a7e1`, `d0da196`, `c489803` (E-21 to E-23) and ops-agent `4d4aeaa` (E-24) | platform | Done |
| README / `PLATFORM_FACTS.md` test counts to 168 unit / 193 IT / 24 UI | reconcile-ai | Done (uncommitted) |
| KEDA section in `k8s/README.md` | reconcile-ai | Done (uncommitted) |
| ai-gateway is 3 commits ahead of `origin/main` (unpushed) | ai-gateway | Open: your push |
| `D:\Dev\reconcile-ai` is an older second clone with one unpushed commit (`0b04370`) | reconcile-ai | Decide: drop or review; source of truth is the `ReconcileAI_Phase1` checkout |
