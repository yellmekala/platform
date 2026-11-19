# Platform status tracker

One view of what is built, what still needs feature testing, and what is not started, across the four repos.
Stages and IDs follow `docs/IMPLEMENTATION_PLAN.md`; evidence IDs (E-xx, S-x) are rows in
`evidence/EVIDENCE_REGISTER.md`. A feature is **Done** only when it has a register row.

- **Repos:** paths come from `.env` (`RECONCILE_AI_DIR`, `EKA_DIR`, `GATEWAY_DIR`). No submodules.
- **Live repo state:** run `scripts/check-repos.sh` (branch, head, ahead/behind, uncommitted files, facts file).
- **Last updated:** 2026-11-19 (D1.3.1 closed, local; earlier: 2026-11-18 evening: Phase D1.1 and PQ1.1 work, register v1.18), against reconcile-ai `0add708` plus uncommitted PQ1.1.1/2/6 and PQ1.2.4 files, ai-gateway `db75e82`, EKA `5722356`/`f2ce37e`, ops-agent `f14be6b`.

Status values: **Done** (evidence recorded) · **Built, untested** (code exists, feature test or register row missing) ·
**In progress** · **Not started** · **Optional** · **Cut**.

## Summary

| Stage | Goal | Status |
|---|---|---|
| Q0 | Docs and claims match evidence; identity proven | Done |
| Q1 | reconcile-ai uses tenant-isolated EKA knowledge safely | Q1.1–Q1.5 Done, CI green (E-25, `ci` #52); **Q1.6 and Q1.7 Done (local run 2026-11-18, E-26)** |
| Q2 | reconcile-ai model path through ai-gateway | Done (E-17 to E-23; live provider run E-27) |
| Q3 | RERO experiment, keep or cut | **Q3.1 to Q3.6 built on fakes, CI green (2026-11-18, E-31)**; **Q3.7 done 2026-11-18: CUT** (C1, C2, C3 fail; E-32); RERO stays disabled by default; rule frozen at `c489803` |
| Q4 | Compose demo, evaluation, docs | **Done except optional Q4.6**: Q4.1 done (CI run 44293523261); Q4.2, Q4.3, Q4.5 done locally (E-28, E-29, E-30); Q4.4 done (claim map); Q4.6 moved to final phase (LocalStack proof only; real AWS pending credentials) |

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
| Q1.1 | Platform realm use, tenant-id validation, `ServiceTokenProvider` | reconcile-ai | Done, CI green (E-25, `ci` #52; 166/193 at the time): `TenantServiceTokensTest` (12) | Cache, refresh and typed-failure tests; secrets only from the environment |
| Q1.2 | `KnowledgeSearchPort`, `EkaKnowledgeClient` (timeouts, breaker) | reconcile-ai | Done, CI green (E-25, `ci` #52; 166/193 at the time): `EkaKnowledgeClientTest` (15) | Stub contract test from EKA `openapi.json`, every error row |
| Q1.3 | Query masking, returned-hit screening | reconcile-ai | Done, CI green (E-25, `ci` #52; 166/193 at the time): `EkaKnowledgeClientTest`, `InvestigationKnowledgeQueryTest` (3) | IBAN masked on the wire; suspect hit dropped, content not logged |
| Q1.4 | Outcomes `ok`/`empty`/`unavailable`/`rejected`; `KNOWLEDGE_FAIL_CLOSED` | reconcile-ai | Done, CI green (E-25, `ci` #52; 166/193 at the time): `KnowledgeResultTest` (4), `KnowledgeOutcomeIT` (7), `KnowledgeFailClosedIT` (2) | One test per outcome and per flag value |
| Q1.5 | Knowledge pre-step on the single-call path, admin document endpoints | reconcile-ai | Done, CI green (E-25, `ci` #52; 166/193 at the time): pre-step per the ADR (`KnowledgeNeverCitedTest` (4), `KnowledgeArchitectureTest` (3), `KnowledgeOutcomeIT`). Admin document endpoints are **not built, by decision** (procedures are managed in EKA directly) | Roles, audit, cross-tenant 404, no-EKA-chat architecture test. Decision: knowledge is a deterministic pre-step (the service retrieves from EKA, masks, screens, and passes the hits as evidence to the one governed call). No agent tool on the governed path (agent modes are refused while the gateway route is on). Fail-open by default (`KNOWLEDGE_FAIL_CLOSED=false`), outcome recorded, never auto-resolved. ADR: `reconcile-ai/docs/adr/ADR-Q1-knowledge-prestep.md` |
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
| Q3.1 | Schemas, FastAPI skeleton, config validation, CI | rero (new, sibling of reconcile-ai) | **Done, CI green (2026-11-18, E-31)**: Contract C + 7 schemas/25 examples; FastAPI skeleton, fail-fast config, probes, Dockerfile and CI file (run green). rero: 143 tests green |
| Q3.2 | Service JWT (platform Keycloak), run-token check, internal read-only API, RLS scope | reconcile-ai, rero | **Done, CI green (2026-11-18, E-31)**: ES256 run token, internal read-only chain, atomic tool budget (V16). `RunTokenIT` (15), `InternalApiReadOnlyTest`, `ReroToolBudgetConcurrencyIT` |
| Q3.3 | Idempotent run persistence, TTL purge | rero | **Done, CI green (2026-11-18, E-31)**: idempotent runs, canonical hash excludes tokens, no tokens/prompts/payloads stored, TTL purge, restart = FAILED/RESTARTED |
| Q3.4 | Fixed graph, fake model, atomic tool budget | rero | **Done, CI green (2026-11-18, E-31)**: LangGraph fixed linear graph, fake model, local tool budget and deadline, citation checks |
| Q3.5 | Citation validation, one-way self-check | reconcile-ai, rero | **Done, CI green (2026-11-18, E-31)**: RERO mode (off by default), poll, citation subset check, CHALLENGE → manual review, no resolve/write path (`ReroInvestigationIT` 13, `ReroArchitectureTest`). reconcile-ai 197 unit / 224 IT green |
| Q3.6 | Optional gateway adapter | rero | **Done, CI green (2026-11-18, E-31)**: gateway adapter against a fake gateway; unknown outcome = exactly one request, no retry |
| Q3.7 | Evaluate under the fixed rule; keep or cut | reconcile-ai | **Done 2026-11-18 (E-32): CUT.** Primary 28: root cause 28/28 baseline vs 26/28 RERO (McNemar p = 0.50), one wrong cause to L1 (HRD-002), recall 24/24 vs 23/24; cost 1.34x, p95 0.84x, budget/idempotency pass. RERO stays off by default. Spend 0.0145 USD |

## Q4: portfolio evidence and demo

| ID | Feature | Repo | Status | Feature test |
|---|---|---|---|---|
| Q4.1 | Console: knowledge state, gateway execution metadata, reconcile screen | reconcile-ai `ui/` | **Done (2026-11-18, CI run 44293523261)**: merged in `8c303f9` (#14), extended in `886cc9e` (#19); the #14 run (44245219258) failed and was fixed by `67c4f14` (run 44246955091). Knowledge outcome badge with degraded warning, unknown-outcome warning with reconcile form (APPROVER_L2/SRE_ADMIN), gateway-calls table. Limit: no "latest job for a break" endpoint, so only a job started in the session is shown | Karma 29/29 after D1.1.2 (24/24 before, E-33; was 17) |
| Q4.2 | Compose golden path (Q1 + Q2; RERO optional profile) | platform | **Done local (2026-11-18, E-28)**: `scripts/golden/up.sh` + `golden-path.ps1`; paid (gpt-4o-mini via the gateway). Found and fixed a card-masking gap | Both demos resolved, audit chain valid |
| Q4.3 | Evaluation report: counts, intervals, failures, limits | reconcile-ai, platform | **Done for the 28-case run (2026-11-18, E-29)**: root cause 27/28 both; route 19/28 integrated vs 24/28 baseline, all five differences cautious. Ablation (E-30, gateway on, knowledge off) returned 24/28 = baseline, so the drop is attributable to the knowledge pre-step on this corpus, not the gateway; next step (relevance threshold) not done; n=28, not significant (exact p = 0.375) | Counts reported, no intervals |
| Q4.4 | README and architecture diagram, every claim mapped | platform | **Done (2026-11-18)**: 23 claims checked against the register and proof docs; 5 stale statements fixed, 1 unbacked (24 UI specs) labelled, since backed by E-33 (PQ1.1.3). Claim map: [`docs/proof/q4-4-claim-map-2026-11-18.md`](proof/q4-4-claim-map-2026-11-18.md) | Claim-to-register check passed |
| Q4.5 | Two demos: golden path, deliberate failure | platform | **Done local (2026-11-18, E-28)**: happy path and `-EkaDown` | Both demos passed; not run on a clean-stack CI |
| Q4.6 | Optional AWS deploy-record-destroy | platform | **Moved to the final phase, pending real AWS credentials (2026-11-18).** Fake-AWS proof exists: reconcile-ai CI job `terraform apply + destroy against LocalStack` green on `ci` #56 (`67c4f14`), plus `terraform fmt/validate/test/tflint/checkov`. Real deploy-record-destroy via `deploy-aws.yml` not run: no AWS account credentials yet, and cloud spend needs approval | Real run with credentials, cost recorded, destroy confirmed |

## Adjacent repo: ops-agent (outside the Q0-Q4 stages)

Incident-triage agent for the ai-gateway stack (`OPS_AGENT_DIR`; ai-gateway ADR-18). Alertmanager webhook, four
read-only audited tools, run guardrails, triage email. Since D1.3.1 (done locally 2026-11-19) it routes model steps through the gateway in `gateway` mode (the default; `direct` is for local dev); before that it called OpenAI directly ([contract](../contracts/gateway/tool-calling.v1.md)). The plan keeps it
separate ("no merge of the two incident agents").

| Item | Status |
|---|---|
| Webhook intake, read-only tools, audit, guardrails, email (`4d4aeaa`) | Done (E-24); scripted-model tests, one fixture live run in ops-agent `docs/evidence/live-triage.md` |
| End-to-end run against the gateway demo stack (alert fires, email arrives) | Done through the gateway (D1.3.1, local 2026-11-19; CI green: ai-gateway 2694b5b, CI 44439544943 + 44439544776 green; ops-agent 76535a3, CI 44439481155; main 402978e (PR #3) CI 44440393517 green; platform e612079, CI 44439437525 green): stub e2e and one live gpt-4o-mini run, E-50, E-51 |
| Gateway mode (`GatewayChatModel`, default), ADR-0003, NetworkPolicy template | Done (D1.3.1.6 to D1.3.1.8, E-49); 26 unit / 28 IT green |

## Phase D: implementation backlog (added 2026-11-18)

Pending implementation work found in the cross-repo review on 2026-11-18. Feature-testing items are tracked separately.
**D1.1** = higher priority (best value for the cost, no cloud credentials needed). **D1.2** = lower priority, larger,
or blocked on credentials. Paid runs and cloud spend need approval each time. RERO is cut (E-32) and gets no further work.

### D1.1: high priority

| ID | Item | Repo | Why (ROI) | Needs | Size | Status |
|---|---|---|---|---|---|---|
| D1.1.1 | Knowledge relevance filter: add a procedure to the prompt only above a relevance score or when it matches the break category; keep fail-open | reconcile-ai | Fixes the measured route drop (85.7% → 67.9%, E-30); a strong before/after interview story | Free to build; re-measure is a small paid run | M | **Done (2026-11-18, CI run 44293523261, `886cc9e`)**: `KnowledgeRelevanceFilter` (score floor + category match), all-dropped = EMPTY/FILTERED_LOW_RELEVANCE; **effect measured in PQ1.2.4 (E-36): partial, route 21/28 (75.0%) in each of 3 runs vs 19/28 unfiltered and 24/28 baseline; 95% interval 56.7% to 87.3%, not significant; the EKA corpus was reseeded (caveat)** |
| D1.1.2 | "Latest job for a break" endpoint, used by the console | reconcile-ai | Console shows knowledge/gateway panels only for a job started in the session (Q4.1 limit) | None | S | **Done (2026-11-18, CI run 44293523261, `886cc9e`)**: `GET /breaks/{id}/investigations/latest`, console loads it; `LatestInvestigationIT` (5), UI 29/29 |
| D1.1.3 | Trivy image scan fails the build on HIGH/CRITICAL (today report-only) | reconcile-ai | Supply-chain gate expected in BFSI CI | None | S | **Done (2026-11-18, CI run 44293523261, `886cc9e`)**: first gated run (PR #19) failed on 32 HIGH/CRITICAL findings; 26 cleared by patch overrides in pom.xml, 4 with no fix inside the Boot 3.5/Spring AI 1.1 lock accepted in `.trivyignore` (expiry 2027-02-28); gate green on main (run 44293523261); E-40 |
| D1.1.4 | Idempotency-Key header on state-changing APIs and RFC 7807 problem+json errors | reconcile-ai | API hygiene items listed as not built in `PLATFORM_FACTS.md` | None | M | **Done (2026-11-18, CI run 44293523261, `886cc9e`)**: Idempotency-Key filter (V17, `IdempotencyIT` 10) and problem+json (`ProblemJsonIT` 6) |
| D1.1.5 | Return sensitivity level and time-to-first-token to callers (already stored in the ledger) | ai-gateway | Small change; makes governance visible to consumers | None | S | **Done (2026-11-18, CI run 44294126736, `de74e75`)**: `dataSensitivity` on /chat + stream final/error events, `firstTokenMs` on stream final events, additive v1 schema; `ResponseFieldsIT` (5) vs ledger rows; gateway `mvnw verify` green; schema copies synced to platform, rero, reconcile-ai; **CI green (`image` 44294127321, `ci` 44294126736; E-37)** |
| D1.1.6 | Alert-to-report completion check and a failure drill (an accepted alert must end in a sent report) | EKA | Closes a reliability gap in the triage path | None | M | **Done (2026-11-18, CI run 44296520354, `5722356`; the run on `c5ae4b4` failed on lint)**: 3-min investigation cutoff with runbook-only fallback, failure notice, journal + restart recovery, missing recipient = failed; ADR-033; 12 new tests (ops-agent 92 green); `triage_failure_drill.sh` 14/14; Java jobs green; Python lint failed on a pre-existing long line (since 2026-11-14), fixed; CI green (44296520354); E-38 |
| D1.1.7 | Run recovery after restart for ops-agent | ops-agent | Same safety property the other services already have | None | M | **Done (2026-11-18, CI run 44296513415, `fd5f99c`; merged to main in `82349c0`, run 44331589634)**: heartbeat lease, recovery sweep, bounded resubmit (3), OUTCOME_UNKNOWN never redone, dedupe; ADR-0001, V2 migration, `RunRecoveryIT` (6 tests); `mvn verify` 25/25 locally; first CI run failed on a test race in `liveRunIsNotStolen` (clock advanced before the model call), fixed; CI green (44296513415); E-39 |

### D1.2: lower priority

| ID | Item | Repo | Needs | Size | Status |
|---|---|---|---|---|---|
| D1.2.1 | Caffeine L1 cache in front of the Redis semantic cache | reconcile-ai | None | M | **Done (2026-11-18, CI run 44333738072, `60e2556`)**: `TieredSemanticCache` (Caffeine L1, off by default, tenant-scoped keys, never outlives Redis), tier metric; `TieredSemanticCacheIT` 8/8 on real Redis; L1 p50 0.16 ms vs Redis 6.2 ms (one laptop) |
| D1.2.2 | Expose read-only tools over MCP (token-based tenant design first) | reconcile-ai | None | L | **Done (2026-11-18, CI run 44333738072, `60e2556`)**: ADR first; Spring AI MCP server WebMVC stateless, off by default; 4 read tools; tenant from JWT only; roles analyst/approvers; per-tenant rate limit; audit without arguments; Origin allow-list; `McpReadOnlyServerIT` 6/6. CVE-2026-35568 applies when enabled (mitigated by token + Origin check, not fixed); json-schema-validator moved to 2.0.0 |
| D1.2.3 | `SECURITY_AUDITOR` read endpoint and identity-provider login for the console | ai-gateway | None | M | **Done (2026-11-18, CI run 44328998991, `557762c`)**: SECURITY_AUDITOR read-only /api/v1/audit/* (tenant-scoped, 31-day/500-row caps, no request text); console OIDC+PKCE login beside token paste; `AuditorAccessIT` 5, `ConsoleOidcLoginIT` 3 on real Keycloak 26.3 (Testcontainers), Playwright 3 specs; realm partial-import file to apply to the platform realm |
| D1.2.4 | Evaluation depth: drift alerts, human review of high-risk prompts, frozen baseline | ai-gateway | None | L | **Done (2026-11-18, CI run 44328998991, `557762c`)**: review queue (V13, no prompt text, RISK_REVIEWER, no self-review, `ReviewQueueIT` 5); drift job vs frozen baseline + metrics + `GatewayEvalDrift`/`Stale` alerts (promtool), `EvalDriftIT` 3; baseline pinned by checksum; stub only (real-model baseline needs a paid run); full verify 482 unit / 386 IT green |
| D1.2.5 | Reranking on by default, after a larger evaluation set | EKA | None | M | **Evaluated, default stays OFF (2026-11-18)**: eval set 44→96 answerable (+24 unanswerable); rerank improves MRR 0.967→0.995 (paired +0.028, CI +0.005..+0.054) but p95 1526 ms fails the pre-set 500 ms limit; ADR-032 updated; rerank score now returned; CI green (run 44329469296, `e3264be`; the run on `f37e3ba` failed on a lint line length) |
| D1.2.6 | Hosted identity provider (Entra ID or similar) beside Keycloak | EKA | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| D1.2.7 | JWT and tenant model for ops-agent | ops-agent | None | M | **Done (2026-11-18, CI run 44331589634, merge `82349c0`, PR #1; code in `16dd0d2`)**: ADR-0002, resource server (audience `ops-agent`, required `tenant_id`), roles OPS_ALERT_SENDER / OPS_RUN_VIEWER, tenant-scoped reads (404 cross-tenant), V3 tenant column, dedupe per tenant, legacy shared-token webhook behind config; 34 tests green locally; not yet against real Keycloak (platform realm needs an ops-agent client) |
| D1.2.8 | Q4.6 AWS deploy-record-destroy (see Final phase) | platform, reconcile-ai | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| D1.2.9 | ai-gateway Terraform apply and GitHub OIDC; EKA Terraform gaps (ops-agent on ECS, WAF, CI deploy role) | ai-gateway, EKA | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| D1.2.10 | Embedding fine-tune on SageMaker, only with a real corpus and an evaluation harness | ai-gateway, EKA | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| D1.2.11 | Real SMTP delivery configuration | ops-agent, EKA, reconcile-ai | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| D1.2.12 | Break-specific knowledge query: build the EKA query from the break's own fields (category hint, sources, variance) instead of one generic query, so the relevance filter can separate breaks (follow-up to PQ1.2.4, E-36) | reconcile-ai | None to build; re-measure is a small paid run | M | **Done (2026-11-18, CI run 44333738072, `60e2556`)**: `BreakKnowledgeQuery` default on; paid re-measure 2 x 28: route 23/28 and 22/28 (vs PQ1.2.4 21/28, baseline 24/28); Wilson CIs include baseline, not significant; min-score 0.61 (midpoint rule) dropped nothing, category match dropped 33/75; MIS-001..003 still lost (no category words); spend 0.0094 USD (ledger) |

### D1.3: gateway tool calling (major change)

| ID | Item | Repo | Why | Needs | Size | Status |
|---|---|---|---|---|---|---|
| D1.3.1 | Tool-calling passthrough in the gateway: `tools` / `toolCalls` / `TOOL` role on `/chat`, OpenAI and Bedrock mapping, stub scripted tool calls, per-client tool allow-list, injection guard and masking on tool results, ledger stores tool names and counts only, per-run step and token limits (`X-Agent-Run-Id`); ADR. Then ops-agent `GatewayChatModel` with gateway mode as default, OpenAI key only on the gateway, egress blocked, build test against a direct provider URL | ai-gateway (major), ops-agent (adapter) | Removes the ops-agent bypass: every agent step goes through ledger, budget, routing and guards | Free with the stub provider; one live check about 0.003 USD needs approval | L | **Done (local, 2026-11-19; CI green: ai-gateway 2694b5b, CI 44439544943 + 44439544776 green; ops-agent 76535a3, CI 44439481155; main 402978e (PR #3) CI 44440393517 green; platform e612079, CI 44439437525 green)**: sub-items below. Open items listed under the sub-items |

D1.3.1 sub-items (per `docs/IMPLEMENTATION_PLAN.md` section 7.1; all local, 2026-11-19; CI green: ai-gateway 2694b5b, CI 44439544943 + 44439544776 green; ops-agent 76535a3, CI 44439481155; main 402978e (PR #3) CI 44440393517 green; platform e612079, CI 44439437525 green):

| ID | Item | Status | Evidence |
|---|---|---|---|
| D1.3.1.1 | ADR in ai-gateway | **Done**: ADR-24 | E-48 |
| D1.3.1.2 | Gateway core and API (`tools`, `toolCalls`, `TOOL` role, `INVALID_TOOLS`, streaming rejects `tools`) | **Done** | E-48, E-50 |
| D1.3.1.3 | OpenAI and Bedrock mapping, stub scripted tool calls, `422 TOOLS_NOT_SUPPORTED` | **Done** for OpenAI and stub; live Bedrock tool calling **open** (needs AWS) | E-48, E-50 |
| D1.3.1.4 | Governance: allow-list (`403 TOOL_NOT_ALLOWED`), guard and masking on tool results, run limits (`429 AGENT_RUN_LIMIT` at step 13), ledger holds tool names only | **Done** | E-48, E-50 |
| D1.3.1.5 | Gateway tests: `mvn verify` 514 unit / 398 IT green | **Done** | E-48 |
| D1.3.1.6 | ops-agent `GatewayChatModel`, `opsagent.model.mode=gateway` (default), ADR-0003 | **Done** | E-49 |
| D1.3.1.7 | ops-agent egress: no OpenAI key in ops-agent, NetworkPolicy template | **Done** as a template; real-cluster apply **open** | E-49, E-50 |
| D1.3.1.8 | ops-agent tests (26 unit / 28 IT green) and platform realm clients (`ops-agent-gateway` plus the merged ops-agent and gateway-console clients and roles; `KC_OPS_AGENT_GATEWAY_SECRET` in compose, `.env.example`, CI) | **Done**; a bug found by the e2e run (status `OK` vs `SUCCEEDED`) was fixed | E-49, E-50, E-52 |
| D1.3.1.9 | Docs and proof: tracker, register, README, contract (example corrected), proof docs | **Done** | E-48 to E-52 |
| D1.3.1.10 | Live check: one `gpt-4o-mini` triage run through the gateway | **Done**: 1 run, 2 steps, 3 tool calls, 1771 input / 210 output tokens, USD 0.000392 (cap 0.25), run DONE, report parsed, email sent | E-51 |

Open after D1.3.1:

- Live Bedrock tool calling (needs AWS; final phase).
- The 403 and 429 mapping in ops-agent is proven only against the fake gateway.
- Real-cluster NetworkPolicy apply.
- Full-stack login test across all services (INT-3).
- Alertmanager oauth2 login to ops-agent (part of INT-2).

## Phase Q: feature-testing backlog (added 2026-11-18)

Pending tests, runs and evidence work from the 2026-11-18 cross-repo review. Implementation work is tracked in Phase D.
IDs use the prefix `PQ` because Q1.1 to Q1.7 already name the EKA knowledge stage above.
**PQ1.1** = high priority (best value for the cost, mostly free). **PQ1.2** = the rest (paid, needs credentials, or low value).
Paid runs and cloud spend need approval each time.

### PQ1.1: high priority

| ID | Item | Repo | Needs | Size | Status |
|---|---|---|---|---|---|
| PQ1.1.1 | Run `RealGatewayIT` against the spike stack and record it; update E-20 from "doc only" | reconcile-ai, platform | Free, local stack | S | **Done (2026-11-18, E-20)**: `RealGatewayIT` 1/1 on the local spike stack, stub provider, cost 0; E-20 moved from doc only to local pass |
| PQ1.1.2 | Per-tenant gateway credentials tested against a real realm with a second Keycloak client | reconcile-ai | Free, local | S | **Done (2026-11-18, E-34)**: `RealGatewayPerTenantIT` on the real realm with two clients; cross-tenant read denied both ways; local, opt-in |
| PQ1.1.3 | Register row for the 24 UI specs (claim-map row 13); CI links for E-18, E-19, E-21, E-22 | platform | Free | S | **Done (2026-11-18)**: UI specs E-33 (24/24, then 29/29, CI green); CI links added to E-18 (43785259349), E-19 and E-21 (43853894668), E-22 (44246955091) |
| PQ1.1.4 | Refresh register rows still "local only" or "doc only": E-07, E-08, E-11, E-14, E-15, E-20, E-23 | platform | Free | S | **Done (2026-11-18)**: E-07, E-08, E-11 now CI green (ai-gateway `ci` 44294126736); E-20 local pass (PQ1.1.1). E-14, E-15 (local proof runs) and E-23 (a rule) have no new proof and stay as they are |
| PQ1.1.5 | Fix contradicting docs: Q3.7 "pending" in reconcile-ai and rero guides; tracker "CI pending" for Q1; duplicate 4C/4D README rows; RERO intake listed as planned; stale root `FinalProject/*.md`; EKA tracker header and P10 list; ai-gateway README "planned, not built" | all | Free | M | **Done in the repos this task may edit (2026-11-18)**: Q3.7 pending fixed in reconcile-ai and rero guides; Q1 tracker rows set to CI green; duplicate 4C/4D/4E README rows removed; RERO intake shown as built, off by default, cut; stale root `FinalProject/*.md` marked superseded. EKA and ai-gateway doc items left to their own repos |
| PQ1.1.6 | Golden path and EKA-down demos on a clean stack in CI (local runs only so far) | reconcile-ai, platform | Free | M | **Done locally (2026-11-18, E-35)**: `PlatformGoldenPathIT` and `PlatformEkaDownIT` in the default build, key-free; reconcile-ai verify 211 unit / 250 IT. CI link after the push |
| PQ1.1.7 | ai-gateway: re-run `verify_guide.sh`; add the Playwright golden path to CI; settle the unverified `PLATFORM_FACTS` items (aggregator security, `STREAM_CAPACITY`, token lifetime) | ai-gateway | Free | S | **Done (2026-11-18, E-43)**: `verify_guide.sh` 64/64; `e2e` CI job green (run 44300507908); `PLATFORM_FACTS` items verified |
| PQ1.1.8 | EKA: hand-score the other 36 live answers (only the 8 misses were read) | EKA | Free | S | **Done (2026-11-18, E-41)**: all 44 live answers hand-scored, 44/44 correct and grounded; local, one scorer |
| PQ1.1.9 | ops-agent: check CI ran all 19 tests; test the malformed-JSON 400 body | ops-agent | Free | S | **Done (2026-11-18, E-42)**: malformed JSON gives a clean 400; CI ran 11 unit + 15 IT, all green (run 44298785036) |
| PQ1.1.10 | Feature testing guide and README evidence tables for ai-gateway, EKA, ops-agent | ai-gateway, EKA, ops-agent | Free | M | **Done (2026-11-18)**: ai-gateway (E-43), EKA (E-41) and ops-agent (E-42) have test evidence tables and guides |

### PQ1.2: remaining

| ID | Item | Repo | Needs | Size | Status |
|---|---|---|---|---|---|
| PQ1.2.1 | KEDA overlay on a real cluster (kind + KEDA); only a schema check so far | reconcile-ai | Free, heavier setup | M | **Done (2026-11-19, E-44)**: kind + KEDA 2.21 with stub app and stub Prometheus; ScaledObject Ready, scaled 2→4→6, held during Prometheus outage, slow scale-down per 300 s window. Bug fixed: overlay lacked `namespace: reconcile`. Real app metrics and CPU trigger not proven |
| PQ1.2.2 | ops-agent end to end on the gateway demo stack: alert fires and the email arrives | ops-agent, platform | Paid, small | S | **Done (2026-11-18)**: 3 live alerts (2 via real Alertmanager), gpt-4o-mini, 13/13 tool calls OK, 3 emails in Mailpit, duplicate delivery DUPLICATE; ~0.0025 USD from token counts. ops-agent calls OpenAI directly (gateway has no tool-calling passthrough), so no gateway ledger rows; JWT path not exercised (no realm client) |
| PQ1.2.3 | EKA triage agent and web fallback with a live model against the full stack, plus fallback hit rate | EKA | Paid | M | **Done (2026-11-18)**: 4 live alerts → 4 reports in Mailpit (10–16 s), 19 tool calls audited; report quality mixed (1 fully right, 2 wrong cause; edge/Keycloak absent). Web fallback at default gate 0.50: triggered 0/6 page-answerable (cosine of off-topic questions 0.55–0.67); at 0.72 (tuned post hoc) 4/6 answered; never triggered for corpus questions; 4/4 unanswerable refused. Spend 0.00755 USD. Found: `.env` admin key hash ≠ monitoring/secrets/admin_key |
| PQ1.2.4 | Re-measure after the D1.1.1 relevance filter (more cases or repeated runs for confidence intervals) | reconcile-ai | Paid | M | **Done (2026-11-18, E-36)**: 3 x 28 runs, route 21/28 (75.0%) each; partial help, not significant, corpus reseeded; spend 0.0145 USD |
| PQ1.2.5 | EKA deploy workflow (`jq` step) and queue path on LocalStack | EKA | Free, Docker | S | **Done (2026-11-19, E-45)**: `jq` step 7/7; LocalStack drill ALL PASSED (apply, DLQ redrive after 5 receives, ALARM → SNS → SQS → ops-agent → 1 email; OK and malformed send none; destroy). Real ECS register/deploy needs AWS (final phase) |
| PQ1.2.6 | Live Bedrock runs and the OpenAI vs Bedrock comparison (reconcile-ai 4D, ai-gateway 11.9, EKA) | reconcile-ai, ai-gateway, EKA | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| PQ1.2.7 | Real SMTP delivery in all three services | reconcile-ai, ai-gateway, EKA, ops-agent | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| PQ1.2.8 | Real AWS runs: Q4.6 deploy-record-destroy, S3 export, `terraform apply`, log shipping | all | Needs real keys or accounts | — | **Moved to final phase (2026-11-18)** |
| PQ1.2.9 | TDD §9 open items 4 and 5 and V-6/V-8 (gateway `tenant_id` over 64 characters, similar-break tool fields, default tuning) | platform | Free | S | **Done (2026-11-19, E-46)**: already implemented; tests added (`ClaimShapeValidatorTest` 64 accepted / 65 rejected; `SimilarBreaksToolIT` only 3 fields, same tenant, approved only). Defaults kept against measured p95. TDD §9 items 4, 5, 7 resolved. Open: EKA under concurrent load not run |
| PQ1.2.10 | Record run URLs for E-12 and E-25 (screenshots only so far) | platform | Free | S | **Done (2026-11-19)**: E-12 (6 ai-gateway runs) and E-25 (reconcile-ai run 44228420209) now carry run ids |
| PQ1.2.11 | Extend evidence tables and guides to reconcile-ai Phase 1 to 5 features (see Final phase) | reconcile-ai | Free | M | **Done (2026-11-19, E-47)**: reconcile-ai guide F21–F31 and Phase 1–5 evidence map; README table. Gaps: `docs/media/` empty (E-14 screenshot missing); no register rows yet for audit anchoring, alerts, Bedrock, Terraform |

## Final phase

| Item | Repo | Status |
|---|---|---|
| Extend README "Test evidence" tables and `FEATURE_TESTING_GUIDE.md` to all features in all repos (reconcile-ai Phase 1-5 features, ai-gateway, EKA, ops-agent, rero), each with test method, result and register link | all | Pending (reconcile-ai, rero and platform cover the 2026-11-16 to 2026-11-18 features, first draft 2026-11-18) |
| Q4.6 AWS deploy-record-destroy | platform, reconcile-ai | Pending real AWS credentials (LocalStack proof only); cloud spend needs approval |
| Q3.7 RERO keep/cut evaluation | reconcile-ai, rero | Done (CUT, E-32); README rows and all three guides updated |
| D1.2.6: Hosted identity provider (Entra ID or similar) beside Keycloak | EKA | Pending real keys or accounts (moved 2026-11-18) |
| D1.2.8: Q4.6 AWS deploy-record-destroy (see Final phase) | platform, reconcile-ai | Pending real keys or accounts (moved 2026-11-18) |
| D1.2.9: ai-gateway Terraform apply and GitHub OIDC; EKA Terraform gaps (ops-agent on ECS, WAF, CI deploy role) | ai-gateway, EKA | Pending real keys or accounts (moved 2026-11-18) |
| D1.2.10: Embedding fine-tune on SageMaker, only with a real corpus and an evaluation harness | ai-gateway, EKA | Pending real keys or accounts (moved 2026-11-18) |
| D1.2.11: Real SMTP delivery configuration | ops-agent, EKA, reconcile-ai | Pending real keys or accounts (moved 2026-11-18) |
| PQ1.2.6: Live Bedrock runs and the OpenAI vs Bedrock comparison (reconcile-ai 4D, ai-gateway 11.9, EKA) | reconcile-ai, ai-gateway, EKA | Pending real keys or accounts (moved 2026-11-18) |
| PQ1.2.7: Real SMTP delivery in all three services | reconcile-ai, ai-gateway, EKA, ops-agent | Pending real keys or accounts (moved 2026-11-18) |
| PQ1.2.8: Real AWS runs: Q4.6 deploy-record-destroy, S3 export, `terraform apply`, log shipping | all | Pending real keys or accounts (moved 2026-11-18) |
| Make the remaining private repos public (reconcile-ai, ai-gateway; ops-agent and platform made public 2026-11-19, history scan run after the switch): first a read-only scan of each repo's full git history for secrets (gitleaks or trufflehog), personal email in commit author metadata, and PII in docs; you decide per repo and flip the visibility yourself. Public repos also get unlimited standard Actions minutes (private plan capped at 2,000 min/month, 90% used on 2026-11-19) | reconcile-ai, ai-gateway | Pending (added 2026-11-19) |

## Housekeeping

| Item | Repo | Status |
|---|---|---|
| Register rows for `e15a7e1`, `d0da196`, `c489803` (E-21 to E-23) and ops-agent `4d4aeaa` (E-24) | platform | Done |
| README / `PLATFORM_FACTS.md` test counts to 168 unit / 193 IT / 24 UI | reconcile-ai | Done; later counts: 197 / 224 / 29 on main (E-31, E-33), 211 / 250 locally with PQ1.1.6 (E-35) |
| KEDA section in `k8s/README.md` | reconcile-ai | Done (`5b4432f`, CI run 44423686771) |
| ai-gateway is 3 commits ahead of `origin/main` (unpushed) | ai-gateway | Done (0 ahead; pushed, CI run 44423904342 on `300a310`) |
| An older second local clone of reconcile-ai has one unpushed commit (`0b04370`) | reconcile-ai | Decide: drop or review; source of truth is the main local checkout |
