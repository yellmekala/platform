# platform: cross-repo feature testing guide

The platform repo owns no service code. It owns what the services share (contracts, Keycloak realm, Compose files,
golden-path scripts) and the **evidence**: `evidence/EVIDENCE_REGISTER.md`. This guide covers the cross-repo view of
the features tested on 2026-11-16 to 2026-11-19 (sections P13 to P20 were added on 2026-11-19: results table, why it was built this way, trade-offs, limits of the evidence, pending). Per-feature tests inside a service are in that repo's guide:
`reconcile-ai/docs/testing/FEATURE_TESTING_GUIDE.md` (F1 to F14) and `rero/docs/testing/FEATURE_TESTING_GUIDE.md`
(R1 to R8). Paths to other repos are shown as code, not links, because the repos live in separate folders.

## Index

- [How to read the evidence register](#how-to-read-the-evidence-register)
- [P1 Contract C and platform CI](#p1-contract-c-and-platform-ci)
- [P2 Real EKA isolation and concurrency, Q1.6 and Q1.7](#p2-real-eka-isolation-and-concurrency-q16-and-q17)
- [P3 Live gateway run, Q2.7](#p3-live-gateway-run-q27)
- [P4 Golden path and EKA-down demo, Q4.2 and Q4.5](#p4-golden-path-and-eka-down-demo-q42-and-q45)
- [P5 Integrated evaluation, Q4.3](#p5-integrated-evaluation-q43)
- [P6 Knowledge ablation, Q4.3](#p6-knowledge-ablation-q43)
- [P7 Claim map, Q4.4](#p7-claim-map-q44)
- [P8 RERO Q3.1 to Q3.6 across three repos](#p8-rero-q31-to-q36-across-three-repos)
- [P9 Q3.7 RERO keep/cut evaluation](#p9-q37-rero-keepcut-evaluation)
- [P10 Q4.6 AWS deploy-record-destroy](#p10-q46-aws-deploy-record-destroy)
- [P11 PQ1.1 and PQ1.2.4 results, 2026-11-18](#p11-pq11-and-pq124-results-2026-11-18)
- [P12 ai-gateway: every feature, test class and evidence](#p12-ai-gateway-every-feature-test-class-and-evidence)
- [P13 D1.3.1 cross-service contract and Keycloak realm clients](#p13-d131-cross-service-contract-and-keycloak-realm-clients)
- [P14 INT-2 Alertmanager OAuth2 login to ops-agent](#p14-int-2-alertmanager-oauth2-login-to-ops-agent)
- [P15 INT-3 full-stack login test](#p15-int-3-full-stack-login-test)
- [P16 GW-1 gateway console PKCE login](#p16-gw-1-gateway-console-pkce-login)
- [P17 INT-4 concurrent investigations](#p17-int-4-concurrent-investigations)
- [P18 ops-agent against the real gateway: 403, 429 and the live run](#p18-ops-agent-against-the-real-gateway-403-429-and-the-live-run)
- [P19 Repository governance: gitleaks allowlist, view-only license and AI-use policy, canaries](#p19-repository-governance-gitleaks-allowlist-view-only-license-and-ai-use-policy-canaries)
- [P20 AWS guide and the integration finding](#p20-aws-guide-and-the-integration-finding)
- [P21 Q0 spikes S-1 to S-3 and the platform realm](#p21-q0-spikes-s-1-to-s-3-and-the-platform-realm)
- [Latest CI runs](#latest-ci-runs)

## How to read the evidence register

`evidence/EVIDENCE_REGISTER.md` is the single place where a claim is allowed to be called **built** or **tested**. The
rule at the top: a claim with no row is not used in a README, deck or interview.

- **Columns.** `ID` (E-xx), `Claim` (the exact thing shown, with numbers), `Repo`, `Commit SHA` (the code that was
  tested), `Test or command` (class names, scripts, tags), `Date`, `Artifact link` (proof document or CI run), `Status`.
- **Status values.** `CI green` means a CI run link exists. `local pass` means someone ran it on a machine and there is
  no CI link. `doc only` means it is written down but not verified. A row can carry both, for example a local paid run
  that is also covered by a later green CI build of the default suite.
- **Paid runs are never CI.** Rows E-27 to E-30 are opt-in runs with a real model. Their status says local run. A
  paid, approved row is a measurement of one run, not a benchmark.
- **Honest-limit text lives in the row.** Phrases like "not run", "one laptop", "n=28" are part of the claim. Do not quote
  a number without them.
- **Counts do not travel.** A test count belongs to its row and commit. Never reuse 197 unit / 224 IT in a document
  without pointing at E-31.
- **How to add a row.** Run the command in a clean checkout, paste the SHA and the output line, link the CI run if
  there is one, set the status.
- **Where it connects.** `docs/STATUS_TRACKER.md` lists every feature with a register id. A feature is Done only when it
  has a row. `docs/proof/q4-4-claim-map-2026-11-18.md` maps each README claim to a row.

Interview question: *How do you stop a README overclaiming?* I tie every number to a register row with a commit and a
status, and I ran a claim-to-row check (P7) that found and fixed five stale statements.

## P1 Contract C and platform CI

**What and why.** Cross-service contracts are JSON Schemas in `contracts/gateway` and `contracts/rero`. Provider and
consumer tests in each service validate against them, so drift is caught in a build.

**Tests.** Platform CI (`.github/workflows/ci.yml`, job "json, schemas, shell, compose, links, secrets"): no secret-like
files tracked, JSON parses, schemas pass `check-jsonschema --check-metaschema`, shellcheck on scripts, Compose files
render, relative markdown links resolve. Consumer and provider tests: `reconcile-ai` consumer contract tests and `rero`
`test_contract_schemas.py`.

**Run.** CI runs on push and pull request. Locally the same steps need Python and `check-jsonschema`.

**Result.** `ci` #9 green on `1ceb1f1`. E-31.

**Honest limits.** Nothing is compiled here; CI checks structure and links, not behaviour.

**Interview question.** *Why a separate platform repo?* The services sit in different folders and teams; a hub that owns
contracts, realm and evidence keeps each service independent.

## P2 Real EKA isolation and concurrency, Q1.6 and Q1.7

**What.** Tenant B cannot see tenant A's documents through the real EKA edge, and ten concurrent lookups return typed
outcomes. The platform contributes the Keycloak realm (clients `svc-reconcile-tenant-a` and `svc-reconcile-tenant-b`)
and the spike scripts (`scripts/spikes/up.sh`).

**Test.** `RealEkaIsolationIT` (tag `eka`) in reconcile-ai. Free, no model call. Env names: `EKA_LIVE_BASE_URL`,
`KNOWLEDGE_TOKEN_URI`, `KC_SVC_TENANT_A_SECRET`, `KC_SVC_TENANT_B_SECRET`.

**Result (2026-11-18).** 3/3 passed against EKA `3ae3100`; B got EMPTY, 404 on A's document id, not in the listing; 10 of
10 lookups OK, 199 to 380 ms. E-26. One run on one laptop.

## P3 Live gateway run, Q2.7

**Test.** `GatewayLiveProviderIT` (tag `gateway-live`, env `GATEWAY_LIVE_APPROVED`), paid, approved.

**Result (2026-11-18).** One job SUCCEEDED, 719 in / 111 out tokens, 3919 ms, ledger cost 0.00017445 USD, `llm_call` row
matches. E-27. Replaces the earlier "built, not run" note in E-20.

## P4 Golden path and EKA-down demo, Q4.2 and Q4.5

**Test.** `scripts/golden/up.sh`, `scripts/golden/golden-path.ps1` and `-EkaDown`. Stack: Keycloak 8190, EKA edge 8080,
gateway 8280 (ceiling 0.50 USD), reconcile-ai 8085, Postgres 5433. Paid, approved; the provider key lives only in the
git-ignored `.env`.

**Result (2026-11-18).** Demo 1 RESOLVED by a different person, 0.00023460 USD, audit chain valid (13 events). Demo 2
(EKA down) job SUCCEEDED with knowledge UNAVAILABLE/NETWORK, 0.00018810 USD, audit chain valid (20 events). The first
attempt was refused 422 `SENSITIVITY_BLOCKED` at cost 0, which exposed the card-masking gap fixed in reconcile-ai
(guide F9). E-28.

**Honest limits.** One run each; not run on a clean-stack CI; no capacity or provider-outage claim.

**Interview question.** *What did the golden path teach you?* That two layers of detection must agree: the gateway was
stricter than my masker, the failure was safe, and I aligned the masker.

## P5 Integrated evaluation, Q4.3

**Test.** `OpenAiInvestigationEvalIT` (baseline) and `IntegratedPlatformEvalIT` (tag `platform-live`). 28 labelled
synthetic cases, `gpt-4o-mini`, paid, approved.

**Result (2026-11-18).** Root cause 27/28 in both. Route 24/28 (85.7%) baseline vs 19/28 (67.9%) integrated; citations
valid 100%; recall 100%; p50 2779 ms, p95 3825 ms integrated. All five route differences were cautious. n = 28, not
significant. E-29.

## P6 Knowledge ablation, Q4.3

**Test.** `IntegratedPlatformEvalIT` with `EVAL_KNOWLEDGE=off`, same cases, paid, approved.

**Result (2026-11-18).** Route 24/28 (85.7%), equal to the baseline, so the drop in P5 is attributable to the knowledge
pre-step on this corpus, not the gateway. Exact two-sided p = 0.375 (4/1 split of 5 discordant cases). Ledger 25 OK
rows, 0.00417405 USD; total OpenAI spend that day about 0.0144 USD. The relevance filter was built later and re-measured (P11, E-36). E-30.

**Interview question.** *How did you find the cause?* I changed one variable, kept everything else fixed, and reported
the result with its p-value rather than claiming significance.

## P7 Claim map, Q4.4

**Test.** A manual claim-to-register check: `docs/proof/q4-4-claim-map-2026-11-18.md`.

**Result (2026-11-18).** 23 claims checked, 18 matched as written, 5 stale statements fixed, 1 unbacked claim (24 UI
specs, no register row) labelled as such. No claim removed.

**Honest limits.** A document review, not an automated check.

## P8 RERO Q3.1 to Q3.6 across three repos

**Test.** reconcile-ai: `RunTokenIT` (15), `ReroInvestigationIT` (13), `ReroToolBudgetConcurrencyIT`,
`InternalApiReadOnlyTest`, `ReroArchitectureTest`; rero: 143 pytest tests plus ruff; platform: contract files in
`contracts/rero` plus CI. Fakes only.

**Result (2026-11-18).** reconcile-ai 197 unit / 224 IT; 30 parallel calls vs a budget of 5 gave 5 accepted and 25 x 429.
CI green: reconcile-ai `ci` #59 (PR) and #60 (main) on `9479cdb`, rero `ci` #2 on `b2ba078`, platform `ci` #9 on `1ceb1f1`.
E-31. Not a quality or keep/cut claim.

## P9 Q3.7 RERO keep/cut evaluation

Status: **done 2026-11-18, decision CUT (E-32).** Paid run (approved), both engines on gpt-4o-mini through the real ai-gateway, knowledge off for both, same day. C1 fail (HRD-002: RERO sent a wrong cause to L1 where the baseline chose manual review), C2 fail (root cause 26/28 vs baseline 28/28; McNemar p = 0.50, not significant), C3 fail (evidence recall 23/24 vs 24/24); C4 pass (cost 1.34x), C5 pass (p95 6522 vs 5460 ms), C6 pass (no budget overrun, no duplicate runs, no unknown outcomes). Spend 0.0145 USD from the gateway ledger. RERO stays disabled by default; the Q1/Q2 three-service platform is the final shape. Interview point: the rule was frozen before the code and the negative result is published as it stands. Full report: `reconcile-ai/docs/proof/q3-7-rero-keep-cut-2026-11-18.md`. Original note: Rule frozen before Q3 code (E-23); default decision CUT.

## P10 Q4.6 AWS deploy-record-destroy

Status: **pending real AWS credentials.** Only fake-AWS proof exists: the reconcile-ai CI job
`terraform apply + destroy against LocalStack` was green on `ci` #56 (`67c4f14`), plus `terraform fmt/validate/test/tflint/checkov`.
No real apply has been run; cloud spend needs explicit approval.

## P11 PQ1.1 and PQ1.2.4 results, 2026-11-18

**Relevance filter (PQ1.2.4, E-36).** Same 28 cases, three paid runs (approved, cap 0.10 USD), `min-score` 0.60 fixed
before the runs. Route 21/28 (75.0%) in each run, against 24/28 baseline and 19/28 unfiltered; root cause 27/28.
Wilson 95% interval 56.7% to 87.3%, which contains the baseline. Partial help: two cases recovered, three
missing-entry cases did not. Spend 0.0145 USD. The EKA corpus had to be reseeded (a reconstruction).

**Other results.** `RealGatewayIT` and `RealGatewayPerTenantIT` pass on the local stack (E-20, E-34); the key-free
`PlatformGoldenPathIT` and `PlatformEkaDownIT` run in the default build (E-35, CI link after the push); UI specs are
CI green, 24/24 then 29/29 (E-33); the Trivy gate is green on main (E-40); ai-gateway, EKA and ops-agent results are
E-37 to E-43. Register rows E-07, E-08, E-11, E-18, E-19, E-21, E-22 now have CI links.

**Limits.** One run per live row, synthetic cases, n = 28; the hand scoring (E-41) has one scorer.

## P12 ai-gateway: every feature, test class and evidence

Per-feature detail (commands, expected output, failure modes) is `ai-gateway/docs/testing/FEATURE_TESTING_GUIDE.md`
(T1 to T19) and the README "Test evidence" table in that repo. This section is the cross-repo index of the same
features, so every ai-gateway feature has one row here. Last full run recorded in that repo: 2026-11-19,
`./mvnw -B -ntp verify`, 514 unit and 398 integration run, 4 skipped (need a key), 0 failed, plus 18 Vitest and 7
Playwright specs; stub provider, no spend. Register rows E-07, E-08, E-11, E-20, E-27, E-37, E-43, E-48 to E-53 cover
parts of it. "Local" means a run on one laptop with no CI link; "pending" means no proof exists yet.

| Guide ID | Feature | Tests and proof (names as in the repo) | Result recorded | Status |
|---|---|---|---|---|
| T1 | One call, one ledger row; idempotency | `LedgerCompletenessTest`, `IdempotencyRaceIT`, `ChatEndpointIT` | green 2026-11-18 | CI `verify` |
| T2 | JWT, token lifetime, tenant isolation (cross-tenant 404) | `ChatEndpointIT`, `ServiceTokenIT`, `TenantIsolationIT`; E-34, E-46 | green; `tenant_id` 64 accepted, 65 rejected 401 (E-46) | CI `verify` |
| T3 | Unknown outcome never retried (ADR-12) | `UnknownOutcomeIT` | green 2026-11-18 | CI `verify` |
| T4 | Budget reservation, fails closed | `BudgetReservationConcurrencyIT`, `BudgetStoreIT` | green 2026-11-18 | CI `verify` |
| T5 | Exact and semantic caches, fail open | `CacheControlsIT`, `SemanticCacheIT`, `CacheFailOpenIT`, `CacheKeyCompletenessTest` | green 2026-11-18 | CI `verify` |
| T6 | Masking, risk screen, sensitivity routing (ADR-20) | `PayloadLeakageIT`, `RestrictedNeverReachesPublicModelIT`, `SensitivityRoutingIT`; capture `docs/evidence/phase13/sensitivity-routing.md` | green; a restricted call went to `stub-private`, 422 `SENSITIVITY_BLOCKED` when it could not send | CI `verify`; capture local |
| T7 | Streaming, `STREAM_CAPACITY`, first-token time | `StreamingIT`, `StreamRunnerTest`, `StreamCapacityTest`, `StreamTimingIT`; `docs/evidence/phase13/stream-timing.md` | green; stub timings only, no latency claim | CI `verify`; capture local |
| T8 | Response fields `dataSensitivity`, `firstTokenMs` (D1.1.5) | `ResponseFieldsIT` (5 of 5); E-37 | 5 of 5 | CI green (E-37) |
| T9 | Prompt registry, eval gate, promotion (ADR-7) | `PromptRegistryIT`, `PromotionTransactionIT`, `EvalGateIT` | green; the gate on the stub tests the pipeline, not a model | CI `verify`, `eval` |
| T10 | Outbox, Kafka, aggregator, DLQ | `OutboxTransactionalIT`, `KafkaRelayIT`, `DlqIT`, `RollupIT` | green 2026-11-18 | CI `verify` |
| T11 | Resilience, tenant concurrency, rate limit; shared limiter (ADR-21) | `ConcurrencyIsolationIT`, `RateLimitIT`, `TenantRateLimiterTest`; `docs/evidence/phase13/shared-rate-limit.txt` | three replicas: 10 x 200, 20 x 429; local fallback with Redis stopped | CI `verify`; capture local |
| T12 | Metrics, traces, alert rules | `PrometheusEndpointIT`, `TracePrivacyIT`, promtool rule tests (CI job `telemetry`) | green | CI `verify`, `telemetry` |
| T13 | Ledger export without text (ADR-19), advisory judge (ADR-22) | `ExportIT`, `ExportTenantIsolationIT`, `JudgeScoringIT`, `JudgeIsolationTest`; `docs/evidence/phase11/ledger-export.md` | green; marker text found 0 times in the exported object; **S3 mock only** | CI `verify`; **live S3 pending** |
| T14 | Console unit tests and Playwright golden path | 18 Vitest specs; `e2e/golden-path.spec.ts` (4), `e2e/oidc-login.spec.ts` (3); E-43 | 7 passed on the stub | CI `console`, `e2e` |
| T15 | Architecture rules | `CoreIsFrameworkFreeTest`, `AggregatorIsIndependentTest`, `RepositoryRulesTest` | green | CI `verify` |
| T16 | Auditor role, console OIDC sign-in (D1.2.3) | `AuditorAccessIT` (5), `ConsoleOidcLoginIT` (3, real Keycloak 26.3) | 8 of 8 | CI `verify` |
| T17 | Review queue for high-risk prompts (D1.2.4) | `ReviewQueueIT` (5), `ReviewPolicyTest` | 5 of 5 | CI `verify` |
| T18 | Drift against a frozen baseline (D1.2.4) | `EvalDriftIT` (3), `DriftCheckTest`, `DriftBaselineFileTest`, promtool `GatewayEvalDrift*` | 3 of 3, promtool SUCCESS; baseline is the stub, a real-model baseline is **pending** (paid run) | CI `verify`, `telemetry` |
| T19 | Tool calling through `/chat`, never runs a tool (D1.3.1, ADR-24) | `ToolCallingIT` (7), `ToolStepServiceTest` (6), `AgentRunStoreIT` (3), `OpenAiToolMappingTest` (4), `BedrockToolMappingTest` (5), `PayloadLeakageIT.toolPayloadsDoNotLeak`, `ConsumerContractIT.toolCallingShapes`; E-48 to E-53 | green on the stub; e2e with ops-agent PASS; one live `gpt-4o-mini` run, 2 steps, 3 tool calls, USD 0.000392; OpenAI and Bedrock tool mappings are recorded-shape unit tests only, no streaming of tool calls | CI `verify`; e2e and live local (`docs/proof/d1-3-1-tool-calling-e2e-2026-11-19.md`) |
| none | Live model run (3.8) | `LiveRunIT` (opt-in); `docs/LIVE_RUN_REPORT.md`; E-20, E-27 | one run of 6 calls, `gpt-4o-mini`, figures from the ledger; a sample, not a benchmark | local, paid |
| none | Judge calibration, retrieval harness (14.1, 14.2) | `docs/evidence/phase14/` (`judge-calibration-live.txt`, `retrieval-harness-selftest.txt`), `RetrievalHarnessTest` | one live calibration of 8 cases, exact agreement 0.50; harness self-test uses stand-in embedders and is **not** a model result | local |
| none | Cross-provider comparison OpenAI vs Bedrock (11.9) | `ComparisonHarnessIT`, `ComparisonReportTest`; opt-in `BedrockComparisonIT`, `OpenAiComparisonIT` | harness green on a fake endpoint; **live Bedrock pending (needs AWS credentials)** | CI `verify`; live pending |
| none | Bedrock adapter | `BedrockContractIT`, `BedrockGatewayIT`, `BedrockToolMappingTest`, `FakeBedrockServer` | green on a fake server; **live Bedrock pending** | CI `verify`; live pending |
| none | Load test on the stub (13.3) | Gatling in `perf/`, `perf/run.sh`; `docs/evidence/LOAD_TEST.md` | requests sent equal ledger rows per scenario; laptop, one run each, no capacity claim | local |
| none | Container image, Helm on kind (11.2, 13.4) | `docs/evidence/phase11/image-check.txt`; `docs/evidence/phase13/kind/` | nonroot distroless, exit 143 on stop; kind rollout 58 s, 127 of 127 calls 200, 127 ledger rows, 4 of 4 checks PASS; not HA | local |
| none | Sibling consumer golden path (11.8) | `examples/sibling-consumer`; `docs/evidence/phase11/sibling-golden-path.md` | three calls and their replays recorded | local |
| none | Terraform and GitHub OIDC, SageMaker dry run (11.10, 14.2) | offline `terraform plan` (`docs/evidence/phase11/terraform-plan.txt`, `phase14/sagemaker-plan.txt`), CI `infra-plan` workflow | plan only (64 to add; 70 with the fine-tune flag); dry run uploaded nothing; **real apply and any fine-tune pending (credentials and approval)** | CI plan; apply pending |
| none | Alertmanager e-mail delivery (10.8) | `docs/evidence/phase10/` (Mailpit capture, alerts, dashboard screenshots) | delivered to a mail-capture container; **real SMTP pending** | local |

**Honest limits.** Stub provider almost everywhere; the paid ai-gateway runs are E-27 and the platform evaluations (E-28 to E-32, E-36),
LiveRunIT (3.8), the judge calibration and the D1.3.1 live run. CI run ids for the 2026-11-19 D1.3.1 work are not
recorded in this guide; see E-48 to E-53 for their status. Not covered by any automated test: live Bedrock, any
Terraform `apply`, real SMTP, live S3 export, any fine-tune.

## P13 D1.3.1 cross-service contract and Keycloak realm clients

Status: done locally and CI green on the three repos (2026-11-19). Evidence E-48 to E-52.

| Check | Setup | Result |
|---|---|---|
| Contract `contracts/gateway/tool-calling.v1.md` implemented in the gateway | ai-gateway `ToolCallingIT` (7), `ToolStepServiceTest` (6), `AgentRunStoreIT` (3), `OpenAiToolMappingTest` (4), `BedrockToolMappingTest` (5), `PayloadLeakageIT.toolPayloadsDoNotLeak`, `ConsumerContractIT.toolCallingShapes` | E-48: `mvn verify` 514 unit / 398 IT, 0 failed (ai-gateway `2694b5b`, CI 44439544943 and 44439544776) |
| ops-agent in gateway mode | `GatewayChatModel`, `GatewayModeConfigTest` (a build test rejects a direct provider URL in gateway mode) | E-49: 26 unit / 28 IT green (`76535a3`, CI 44439481155; main `402978e`, CI 44440393517). One bug found by the e2e run and fixed (status `OK` vs `SUCCEEDED`) |
| End to end on the stub provider | Two D1.3.1 proof docs (ai-gateway and ops-agent) | E-50, all PASS: 3 steps, 2 tool calls, audited; ledger holds tool names only; ops-agent holds no provider key; 403 `TOOL_NOT_ALLOWED`; 400 `INVALID_TOOLS` (several cases, including stream); 429 `AGENT_RUN_LIMIT` at step 13; 422 `TOOLS_NOT_SUPPORTED` |
| Realm clients import | Throwaway Keycloak 26.3 imports `keycloak/realm-platform.json`; token decoded | E-52: a token carried `aud=ai-gateway`, `tenant_id`, `azp`, `roles=[GATEWAY_CONSUMER]` (platform `e612079`, CI 44439437525 green) |
| Secret wiring | `.env.example`, Compose and CI | `KC_OPS_AGENT_GATEWAY_SECRET` (name only) is declared next to `KC_ADMIN_PASSWORD`, `KC_SVC_TENANT_A_SECRET`, `KC_SVC_TENANT_B_SECRET`; CI passes a placeholder |

The contract: `POST /api/v1/chat` gains `tools` (1 to 16), `toolCalls`, the `TOOL` role, task class `AGENT_TOOL_STEP`, header `X-Agent-Run-Id` (8 to 128 characters, required with `tools`) and `finishReason`. Errors: 400 `INVALID_TOOLS`, 403 `TOOL_NOT_ALLOWED`, 429 `AGENT_RUN_LIMIT` (12 steps or 40 000 tokens per run), 422 `TOOLS_NOT_SUPPORTED`. The gateway forwards definitions and returns tool calls; ops-agent runs the tools.

**Realm clients (checked against `realm-platform.json` and the INT proof doc).**

| Client | Kind | Audience | Roles and claims | Used by | Secret (name only) |
|---|---|---|---|---|---|
| `svc-reconcile-tenant-a`, `svc-reconcile-tenant-b` | confidential, client credentials | `ai-gateway`, `eka-api`, `rero-api` by scope | tenant `tenant-a` / `tenant-b`; `RERO_CALLER`, `GATEWAY_CONSUMER` on the gateway scope | reconcile-ai | `KC_SVC_TENANT_A_SECRET`, `KC_SVC_TENANT_B_SECRET` |
| `ops-agent-gateway` | confidential, service account | `ai-gateway` | `GATEWAY_CONSUMER`, `tenant_id` `tenant-a` | ops-agent model steps | `KC_OPS_AGENT_GATEWAY_SECRET` |
| `ops-alertmanager-tenant-a` | confidential, client credentials | `ops-agent` | `OPS_ALERT_SENDER` | Alertmanager | generated by Keycloak, read through the admin API at test time |
| `ops-viewer-tenant-a`, `ops-viewer-tenant-b` | confidential, client credentials | `ops-agent` | `OPS_RUN_VIEWER` | read access to runs | generated by Keycloak, read through the admin API at test time |
| `gateway-console` | public, standard flow only, PKCE S256, redirect `http://localhost:5173/*`, direct grants and service account off | `ai-gateway` | `SECURITY_AUDITOR`, `RISK_REVIEWER`, `GATEWAY_OPERATOR` (per user), `tenant_id` `tenant-a` (fixed mapper) | gateway console | none |

**Why it was built this way.** Before D1.3.1 the incident agent called the model provider directly, so its steps had no ledger, no budget and no guard. Putting the policy in one gateway and keeping tool execution in ops-agent means the gateway never needs data access or RBAC for tools, and the provider key lives in exactly one place. The contract file is the single document both repos validate against, so a field cannot drift in one repo only. The ledger stores tool names and counts, never arguments or results, so the audit table cannot leak what a tool returned. One realm with one client per caller and purpose means a token minted for one service does not open another (audience) and the role decides what it may do there.

**Trade-offs and alternatives.**

- A raw OpenAI-compatible passthrough was rejected: governance is weaker. It may come later as a facade over the same policy path.
- Running the agent loop inside the gateway was rejected: the gateway is a stateless policy point and the tools need ops-agent's own data access and RBAC.
- One Keycloak realm with per-service clients was chosen over one realm per service: one issuer and one JWKS for every service, but a mis-mapped audience affects all of them, which is why INT-3 (P15) tests every token against every door.
- Client credentials with per-client secrets were chosen over a shared key: each secret can be revoked alone, at the cost of more `.env` entries.
- Cost: two network hops per agent step.

**Not covered / limits of this evidence.** Streaming of tool calls is not supported in v1 (400). OpenAI and Bedrock tool mappings are recorded-shape unit tests; Bedrock was proven only against a local fake Converse endpoint (E-62, ai-gateway, local). The realm is `start-dev` with throwaway secrets; TLS, token lifetime and real user stores are out of scope.

**Pending.** Live Bedrock tool calling (needs AWS credentials and approval). Tuning the run limits (12 steps, 40 000 tokens) after a measured run.

## P14 INT-2 Alertmanager OAuth2 login to ops-agent

Status: done locally 2026-11-19, free (stub provider, throwaway Keycloak, no cloud). Evidence E-59. CI run id: pending push (no CI job runs it).

| Check | Setup | Result |
|---|---|---|
| A1 Direct `POST /alerts` with the sender token | `scripts/int/int2.sh`, 13 checks; `compose/int/compose.yaml`; ops-agent built from its Dockerfile, gateway mode, legacy webhook token off, audience `ops-agent` | 202 |
| A2 / A3 / A4 No token / garbage bearer / token with audience `ai-gateway` | same | 401 / 401 / 401 |
| A5 Viewer token (`OPS_RUN_VIEWER`, wrong role) | same | 403 |
| B1 Real Alertmanager v0.28.1 `am-sender` (`http_config.oauth2`, client credentials, `client_secret_file`) | `compose/int/alertmanager.oauth2.yml`, three Alertmanager containers on 9394 to 9396 | 1 webhook request delivered, 0 failed |
| B2 / B3 The alert it fired | tenant-a run; tenant-b viewer reads runs | run present (tenant-a, status `FAILED`, 1 tool call, mailed); tenant-b sees 0 |
| B4 Alertmanager `am-viewer` (valid token, wrong role) | same | `unexpected status code 403`, delivered 0 |
| B5 Alertmanager `am-badsecret` (right client, wrong secret) | same | `unauthorized_client`, 12 retry attempts, delivered 0 |
| B6 Runs created by the 403 and bad-secret alerts | same | 0 |

Total **13 of 13**. The runs end `FAILED` with a `JsonParseException` because the stub provider returns non-JSON final text. That is the same as E-53, not an authentication problem: the run still took 2 gateway steps, called a tool and sent mail (Mailpit received it).

**Why it was built this way.** The webhook is the one door an outsider could reach with a guessed token. A 202 can only come from a Keycloak token here because the legacy shared token is disabled. Each sender gets its own client and role, so a stolen sender secret cannot read runs (403) and can be revoked alone. Real Alertmanager containers were used, not curl alone, because Alertmanager's own token request and retry behaviour is what breaks in practice.

**Trade-offs and alternatives.**

- A static bearer-token file (the old way) is simple but never expires and is shared by every sender; OAuth2 adds a Keycloak dependency to the alert path.
- If Keycloak is down Alertmanager cannot fetch a token and alerts do not arrive. A watchdog route that does not depend on Keycloak would cover this: to be confirmed, not built or tested here.
- Counting note: Alertmanager's `notifications_total` counts a failed flush too, so the check uses `notification_requests_total` minus `..._failed_total`.

**Not covered / limits of this evidence.** Stub provider only: no model-quality claim. The compose `int` stack is not in CI because it needs Docker and three sibling repos; a CI job is a follow-up. Keycloak is `start-dev`.

**Pending.** CI run id after push; a CI job for the stack.

## P15 INT-3 full-stack login test

Status: done locally 2026-11-19, free. Evidence E-60. CI run id: pending push.

| Check | Setup | Result |
|---|---|---|
| Token shape per client (audience, `tenant_id`, roles, `azp`) | `scripts/int/int3.sh` section A, 27 checks; ai-gateway (8380), ops-agent (8395), EKA edge (8480), Keycloak (8390) | as designed: tenant clients `aud=ai-gateway` with `RERO_CALLER` and `GATEWAY_CONSUMER`; `eka-api` token has no roles; `ops-agent-gateway` `GATEWAY_CONSUMER`; sender `OPS_ALERT_SENDER`, viewer `OPS_RUN_VIEWER` |
| Acceptance matrix, right door | tenant-a and tenant-b tokens, `ops-agent-gateway`, reconcile-ai RERO-scope token at `POST /chat`; `eka-api` token at EKA `GET /me`; viewers at `GET /runs` | gateway 200 for all four gateway-audience tokens; EKA 200; viewer tenant-a and tenant-b 200 |
| Acceptance matrix, wrong door | same tokens at the other services; no token | wrong audience 401 everywhere; sender at `GET /runs` 403 (wrong role); no token 401 |
| `X-Tenant-Id` header on `/chat` | header set by the caller | 400 (tenant comes from the token only) |
| Tool allow-list by client id | `ops-agent-gateway` with `checkHealth` / `dropTable`; tenant client with `checkHealth` | 200 / 403 `TOOL_NOT_ALLOWED` / 403 |
| Ledger tenant and cross-tenant read | gateway database rows; tenant-b reads a tenant-a invocation | rows carry the token's tenant (tenant-a OK x2 and exact-cache-hit x2, tenant-b OK x1); read gives 404 |
| EKA tenant mapping | tenant-a and tenant-b tokens at the edge | two different owner ids (`user_id` differs) |

Total **27 of 27**, all as expected.

**reconcile-ai, as applicable.** reconcile-ai only calls these services with realm tokens, so its half of the login is the token rows above, minted with its tenant clients. Its own inbound API validates audience `reconcile-api`, which is not a client of the platform realm, so there was nothing platform-side to log in to; a live reconcile-ai run against EKA and the gateway is E-26 to E-29, not repeated. The RERO scope token has `aud=rero-api` (plus `ai-gateway`) and ops-agent accepts only `ops-agent`, so ops-agent refuses it by design (401). RERO is CUT (E-32), so the TDD wording that equates the two audiences matters only if Q3 is ever revived.

**Why it was built this way.** The platform realm is shared, so the risk is not one service mis-validating but the realm issuing a token that opens too many doors. The test decodes claims (payload only, `sub` dropped, secrets never printed) and tries every token shape on every service; the negatives matter more than the 200s.

**Trade-offs and alternatives.**

- Per-service unit tests already exist and stay; they cannot catch a realm misconfiguration, which is the likely failure, so a cross-service matrix was added.
- One realm with per-service clients over per-service realms: simpler operations, wider blast radius (see P13).
- A compose `int` stack is a local proof, not a CI job, because it needs Docker plus the gateway, ops-agent and EKA repos side by side.

**Not covered / limits of this evidence.** No live reconcile-ai run in this pass. EKA proves identity only, no document work (S-2 covers isolation on documents). Stub provider.

**Pending.** CI run id; a CI job for the stack.

## P16 GW-1 gateway console PKCE login

Status: done locally 2026-11-19, free. Evidence E-61. CI run id: pending push.

| Check | Setup | Result |
|---|---|---|
| Authorization code + PKCE S256 for three console users | `scripts/int/pkce_login.py` does what the console's `oidc.ts` does without a browser (discovery, authorize with `code_challenge` and `state`, login form post, redirect with `code`, token call with `code_verifier` and no secret); `int3.sh` section B, 25 checks | tokens with `aud=ai-gateway`, `azp=gateway-console`, `tenant_id=tenant-a` and the user's role |
| Auditor (`SECURITY_AUDITOR`) on the gateway | tokens used on the gateway | `/audit/ledger` 200, `/review-queue` 200, `/admin/budgets/tenant-a` 403, `POST /chat` 403 |
| Reviewer (`RISK_REVIEWER`) | same | `/review-queue` 200; `/audit/ledger` 403; `/admin/...` 403 |
| Operator (`GATEWAY_OPERATOR`) | same | `/admin/budgets/tenant-a` 200; `/audit/ledger` 403; `/review-queue` 403 |
| Console tokens at other services | ops-agent, EKA | 401 (audience mismatch) |
| Refused flows | no `code_challenge`; method `plain`; unregistered redirect URI; wrong `code_verifier`; code replay; wrong user password; password grant and client-credentials grant on the public client | `invalid_request`; `invalid_request`; 400 with no redirect; `invalid_grant`; `invalid_grant`; login form again, no code; `unauthorized_client` |
| CORS preflight | origin `http://localhost:5173` and an unlisted origin | allowed for `http://localhost:5173` only |

Total **25 of 25**. The client was in the realm from the platform file import, so no realm edit was needed.

**Why it was built this way.** A browser app cannot keep a secret, so the client is public and security comes from PKCE S256 and an exact redirect. Refusing `plain`, password grant and client credentials on the public client keeps a leaked client id useless. The role split (auditor reads, reviewer works the queue, operator administers budgets) means no console role can also send chat traffic.

**Trade-offs and alternatives.**

- Scripted PKCE (chosen) tests the realm and the gateway's role rules end to end and runs headless; it does not test the screens. A Playwright run through the real UI against real Keycloak would, at the cost of a heavier setup. The gateway repo covers `oidc.ts` and the console with unit tests (18 Vitest) and Playwright against fakes.
- Console users share one fixed tenant (hard-coded mapper), simple but not per-user; per-user tenants need a realm user-profile change.

**Not covered / limits of this evidence.** **The console UI was not driven in a browser.** Stub provider. `start-dev` Keycloak with throwaway secrets.

**Pending.** A real-IdP browser run of the console; per-user tenants; CI run id.

## P17 INT-4 concurrent investigations

Status: done locally 2026-11-19, free (stub model, local embeddings stand-in with a dummy key, no paid call). Evidence E-63. Full proof: `reconcile-ai/docs/proof/int-4-concurrency-2026-11-19.md` and raw `int-4-raw/`. CI run id: pending push. Scripts: `scripts/int4/` (`start_app.sh`, `load.py`, `burst.py`, `leak.py`, `fake_embeddings.py`, `down.sh`), `compose/int4/`; own ports (Keycloak 8590, gateway 8580, EKA edge 8680, reconcile-ai 8585).

| Check | Setup | Result |
|---|---|---|
| N = 10, default pool | reconcile-ai through real ai-gateway (stub) and real EKA edge | 10 of 10 SUCCEEDED; end-to-end p50 3.4 s, p95 5.2 s |
| N = 25, default config | same | 20 accepted, 5 refused 429 `Retry-After: 3` by reconcile-ai's own start limiter; the 5 breaks stay `READY_TO_INVESTIGATE` |
| N = 25, wide pool, fail-open | pool 25, start limiter raised | 25 of 25 SUCCEEDED (p50 6.5 s, p95 7.7 s); 2 EKA lookups `UNAVAILABLE / RATE_LIMITED` (continued); 2 gateway 429s retried once under the same idempotency key and succeeded |
| N = 25, fail-closed | `KNOWLEDGE_FAIL_CLOSED=true` | 22 SUCCEEDED, 3 `FAILED / KNOWLEDGE_UNAVAILABLE` (2 rate limited, 1 timeout), no model call on the failed ones; re-run 3 of 3 SUCCEEDED |
| EKA core paused | `docker pause` during load, N = 10 then 5 | 10 of 10 lookups `TIMEOUT`, jobs still SUCCEEDED to manual review; then `CIRCUIT_OPEN` for the next 5 (jobs 0.6 s) |
| Direct burst, EKA edge | 40 and 60 parallel searches | 40: 21 x 200 / 19 x 429; 60: 21 / 39; every 429 has `Retry-After: 1` |
| Direct burst, gateway | 40 and 60 parallel chats | 40: 11 / 29 (`TENANT_CONCURRENCY_LIMIT`); 60: 42 / 18 (`RATE_LIMITED`) |
| Safety | all runs | no crash, no stuck job; all 95 proposals routed `MANUAL_REVIEW`; no break `RESOLVED` (auto-resolve off); audit chains valid |
| Log leak scan | reconcile-ai logs of every run; gateway, EKA edge, core, worker, Keycloak container logs | 0 hits for JWT shape, Bearer value, analyst note, stub reply, evidence text and the four secret values |

The EKA part of the result: the edge limits per user at burst 20 plus 5 per second in memory (`EdgeProperties.RateLimit`, ADR-025), which is why 40 parallel searches give 21 x 200 and 19 x 429. reconcile-ai maps an EKA 429 to the knowledge outcome `UNAVAILABLE / RATE_LIMITED` (the `RATE_LIMITED` handling) and carries on without procedures under the default fail-open.

**Why it was built this way.** Limits only matter if the caller survives them. Each source of 429 (reconcile-ai's start limiter, EKA's per-user limiter, the gateway's tenant limits) was triggered on purpose and each outcome was read from the job record, not inferred. The leak scan covers the failure that matters most in a regulated setting: payload or secret text in logs under error conditions.

**Trade-offs and alternatives.**

- EKA lookups are not retried inside reconcile-ai (knowledge is advisory); a short backoff on `Retry-After: 1` is a possible later improvement, not a defect.
- Fail-open (default) keeps investigations moving but 8 percent (N = 25 wide, fail-open) of them ran without procedure context; fail-closed (12 percent here failed retryably) never runs without it. The choice is per deployment.
- The default pool of 2 to 4 workers keeps reconcile-ai under the EKA limit by itself; widening it needs the EKA limit raised or its shared Redis limiter.

**Not covered / limits of this evidence.** One laptop, one run of each scenario, stub latency (about 0.4 to 0.9 s a call), at most 25 parallel, one replica of every service, no real provider: behaviour figures, not capacity. The EKA edge log was read as the Docker tail (1000 lines); gateway ledger and database contents were not scanned.

**Pending.** Follow-ups noted as in progress by another agent and not shown as done in the proof doc: a retry on the EKA 429, a full-log and ledger/database leak scan, N = 50 and 100, two tenants loading together, two replicas, a real `gpt-4o-mini` latency run (paid, needs approval). To be confirmed when that work lands. CI run id.

## P18 ops-agent against the real gateway: 403, 429 and the live run

Status: done 2026-11-19. Evidence E-53 (local, free, CI run id pending push) and E-51 (one live run, paid, approved).

| Check | Setup | Result |
|---|---|---|
| Tool off the allow-list | real gateway, real Keycloak, stub provider; ops-agent proof `docs/proof/d1-3-1-gateway-errors-2026-11-19.md` | gateway 403 `TOOL_NOT_ALLOWED`; run `FAILED/GATEWAY_TOOL_NOT_ALLOWED`, 1 step, 0 tools, email sent |
| Step limit | same, 12 steps then a 13th | 429 `AGENT_RUN_LIMIT`; run `STOPPED/GATEWAY_RUN_LIMIT`, 13 steps, 12 tool calls audited; tokens match the gateway's `agent_run_usage` |
| Robustness | both runs | no crash, no secret or payload in logs or email; no code change |
| Live triage run (E-51) | one `gpt-4o-mini` run through the gateway, approved cap USD 0.25 | 1 run, 2 steps, 3 tool calls (`checkHealth`, `queryPrometheus`, `readRunbook`), 1771 input / 210 output tokens, cost USD 0.000392; run DONE, report parsed, email sent |

**Why it was built this way.** Until this run the 403 and 429 mapping was proven only against a fake gateway (E-49). The real gateway confirms the codes and shows that the ledger usage and the agent's own accounting agree. The live run proves the production path with a real model: the provider key exists only on the gateway.

**Trade-offs and alternatives.** Keeping the fake-gateway proof only is faster but cannot show the usage agreement. A larger live sample would give quality figures; one run gives none, by design, to keep spend at USD 0.000392.

**Not covered / limits of this evidence.** One live run: no quality or latency claim. Stub provider for the error paths. Real-cluster NetworkPolicy apply is tracked separately in the tracker.

**Pending.** Live Bedrock tool calling (needs AWS). CI run id for E-53.

## P19 Repository governance: gitleaks allowlist, view-only license and AI-use policy, canaries

Status: documents, `LICENSE` files and file headers done (2026-11-19); four `LICENSE` files are not committed yet; manual security steps are owner actions and pending.

| Check | Setup | Result |
|---|---|---|
| Gitleaks allowlist | `.gitleaks.toml` (`useDefault = true`), committed in `5106b24` | exempts only `contracts/rero/examples/*.json` (fake JWTs used as contract examples); no other path. CI run id for that commit: to be confirmed |
| AI-use policy in every repo | `AI_USE_POLICY.md` file check, 2026-11-19: reconcile-ai, ai-gateway, EKA, ops-agent, rero, platform | present in all six; each README has a "License and AI use" section; policy commits include platform `c25bf6e`, EKA `8020fb0`, rero `7c1c4ae`, each merged by PR #1 |
| What the policy prohibits | reading the policy | training or fine-tuning, giving the code to an AI system to analyse or reproduce it, inclusion in datasets or indexes, automated scraping; all without written permission; the owner's own use is excluded |
| License files | `ls` and `git status` of each repo root, 2026-11-19 (checked twice; the second check was after 17:00) | a view-only proprietary `LICENSE` is present in the working tree of all six repos; it is committed in ai-gateway and reconcile-ai (commits `a933e19`, `eb2362b`, which replaced Apache-2.0) and still **untracked (uncommitted)** in platform, EKA, ops-agent and rero; `NOTICE` in reconcile-ai. Commit and CI: to be confirmed |
| Canary marker per repo | format `<repo>-canary-<20 hex>`, in each README and policy (values not repeated here) | present in all six policy files |
| Copyright and canary headers | `git grep` of the marker, EKA | 269 tracked files carry it: 267 source files (169 `.py`, 73 `.java`, 25 `.ts`) plus README and the policy; commit `c8121ac`. Header: copyright, SPDX `LicenseRef-Proprietary`, canary |
| Deliberate exclusion | EKA | `eval/corpus/RetryPolicy.java` has no header, because it is evaluation data and questions cite its text and line numbers |
| Platform | `git grep` | marker in README and policy only (commit `1c27374`); platform has no header on scripts or YAML |
| Other repos | `git grep` counts of files containing a marker, including docs | ai-gateway 530, reconcile-ai 386, ops-agent 43, rero 24 (counts, not a per-file audit) |
| Build still green after the bulk header change | local | reconcile-ai `ui` Karma 29/29 and `ng build` OK; ai-gateway console Vitest 18/18 and `tsc -b && vite build` OK (E-58) |
| robots.txt on the showcase site | file read in the site repo (`robots.txt`) | disallows named AI crawlers (for example GPTBot, ChatGPT-User, ClaudeBot, anthropic-ai, CCBot, Google-Extended, PerplexityBot, Bytespider, Applebot-Extended, Amazonbot, cohere-ai); `User-agent: *` stays allowed so recruiters and search engines can read it. No crawler test was run |

**Why it was built this way.** The repos are shown so reviewers can read them; the owner also wants it stated, in writing and in every file, that reading is the only permitted use. The layers serve different readers: robots.txt for crawlers, the policy for lawyers and operators, headers for anyone holding a single file, the canary for detecting a copy later.

**Trade-offs and alternatives.**

- A policy file and headers are legal notices, not technical controls; compliant crawlers honour robots.txt, others ignore it.
- Blocking all crawlers would hide the portfolio from recruiters, so only named AI crawlers are blocked.
- A hybrid setup (a public portfolio repo plus private code) versus per-file headers is an open owner decision (tracker, final phase).
- Headers add noise to every file and can be stripped; the canary is detection, not prevention.
- A gitleaks allowlist by path is narrower than a regex allowlist; removing the fake JWT examples would lose realistic contract examples.

**Not covered / limits of this evidence.** No search for copies in the wild. Deployed state of robots.txt not fetched: to be confirmed. The platform and EKA header branch `chore/headers-canary` is pushed (tracking branch up to date); its merge state and CI run id are to be confirmed.

**Pending (manual security steps, owner actions that no agent can do).** Repository rulesets and GitHub interaction limits (renew around May 2027), signed commits, 2FA or a passkey, the GitHub Copilot data setting, weekly traffic and fork checks on public repos, a prepared DMCA takedown process, the optional switch to the GitHub noreply address (INT-9, history rewrite). None is verified from the repos; tracker: `docs/STATUS_TRACKER.md`, Final phase.

## P20 AWS guide and the integration finding

Status: document done 2026-11-19. No AWS account, `terraform apply` or paid call was used to write it (stated in the guide).

| Check | Setup | Result |
|---|---|---|
| Guide exists | `docs/deployment/AWS_SETUP_BILLING_DEPLOYMENT_GUIDE.md` and `.pdf` | 1205 lines: account and billing setup, cost control, per-project deploy-record-destroy, final integration runbook, troubleshooting, Appendix G of items marked to be confirmed |
| Per-project assets | reconcile-ai, ai-gateway, EKA, ops-agent, rero | cited with their proof rows (E-45, E-48, E-49, E-54 to E-57, E-59 to E-62); rero is excluded (CUT) |
| Can the four services be applied together as they are? | reading the Terraform roots and guide section 5 | **No.** The roots are independent: reconcile-ai and ai-gateway each create their own VPC, EKA expects an existing `vpc_id`, and **ops-agent has no Terraform**. A shared-VPC platform root does not exist |
| Network options | guide section 5.1 | A: four stacks, one VPC each, public ALBs limited to the owner's /32 (works with existing Terraform). B: new shared-VPC platform root (not written, never run: to be confirmed and test on LocalStack first). C: EKS with the Helm and Kustomize assets (none applied on EKS). Recommendation: B on ECS Fargate, A as fallback |
| Kafka | guide section 5 | **No MSK**: Kafka stays off (`KAFKA_ENABLED=false`); outbox rows wait in Postgres |
| Two different ops agents | guide and repos | EKA's own triage agent (SQS alarm path, inside the EKA repo) and the separate `ops-agent` repo (Alertmanager, gateway mode) are different programs; the two must not be confused when reading the guide (which step applies to which one is to be confirmed per step) |

**Why it was built this way.** Cloud runs cost money and are hard to undo, so the steps, costs and teardown were written first, and the honest finding stated plainly so nobody assumes a one-command deployment of all four services exists.

**Trade-offs and alternatives.** Writing the shared root (option B) is real work and new untested Terraform; option A is quickest but leaves cross-service calls on public ALBs. A guide can go stale, so it names the repo files for re-checking.

**Not covered / limits of this evidence.** Figures not taken from a repo are estimates. Keycloak on AWS has no IaC in the repos. Default tags (`project`, `env`) in each Terraform root: to be confirmed.

**Pending.** Owner decision on the network layer, a LocalStack test of the chosen root, then a budgeted real session (PQ1.2.8, Q4.6; cloud spend needs approval).

## P21 Q0 spikes S-1 to S-3 and the platform realm

Status: done 2026-11-14, local run (no CI job runs them). Evidence S-1, S-2, S-3 in `evidence/spikes/` and the register spike table; realm `keycloak/realm-platform.json`. These are the base the 2026-11-19 identity proofs (P14 to P16) build on.

| Check | Setup | Result |
|---|---|---|
| S-1 one realm, per-tenant client, scoped audiences | `scripts/spikes/up.sh`, `s1.sh`; Keycloak (port 8190), four token shapes for two tenants | pass: 5 x 2 acceptance matrix all as expected; each service accepts only its audience (`evidence/spikes/S-1.md`) |
| S-2 service identity reaches the EKA edge and keeps owner isolation | `s2.sh` against the real EKA edge | pass: two owner ids; tenant B gets 0 hits, 404 on get and delete, empty list; no EKA code change |
| S-3 gateway records usage against the token's tenant | `s3.sh` against the real ai-gateway (stub) | pass: 200 and replay, ledger rows `tenant-a OK` and `IDEMPOTENT_REPLAY`, cross-tenant lookup 404, `eka-api` token 401, tenant header 400 |
| Gateway consumer contract | `ConsumerContractIT` (6) against the v1 schemas in `contracts/gateway/` | gateway `4c6b5c8`, `ci` #23 and `image` #11 green |

**Why it was built this way.** Before any integration code, three questions had to be answered by running things: can one realm give each service its own audience, does the EKA edge keep owner isolation for a machine identity, and does the gateway attribute usage to the token's tenant. Writing the answer down as pass or fail with decoded claims (secrets removed) is what let Q1 and Q2 start.

**Trade-offs and alternatives.** Spikes were free and local, so they prove behaviour on one laptop and not in CI. A per-tenant client does not scale to many tenants; v1 limits it to a few demo tenants and names token exchange or a tenant-aware EKA mapping as future work (BRD section 9).

**Not covered / limits of this evidence.** The spike scripts need the three sibling repos and the `.env` development secrets. EKA has no tenant concept: isolation is per owner, and each tenant client maps to its own owner (confirmed again in INT-3).

**Pending.** Nothing for Q0. Per-tenant owner mapping beyond demo scale is not built.

## Latest CI runs

| Repo | CI run | Commit | Run type |
|---|---|---|---|
| platform | `ci` 44439437525 | `e612079` | D1.3.1 realm clients, structure and links (E-52) |
| ai-gateway | `ci` 44439544943, `image` 44439544776 | `2694b5b` | D1.3.1 tool calling (E-48) |
| ops-agent | `ci` 44439481155; main 44440393517 | `76535a3`; `402978e` | D1.3.1 gateway mode (E-49) |
| reconcile-ai | `ci` 44423686771 | `5b4432f` | KEDA overlay, TDD items, guide F21 to F31 (E-44, E-46, E-47) |
| EKA | `ci` 44420478413 | `4b38a3d` | deploy `jq` and alarm queue drill (E-45) |
| reconcile-ai | `ci` #66 (main) | `886cc9e` | default build, Trivy gate, UI 29/29 |
| reconcile-ai | `ci` #59 (PR), #60 (main) | `9479cdb` | default build, fakes for RERO |
| ai-gateway | `ci` #28 | `db75e82` | full build, `e2e` job |
| ops-agent | `ci` #7 | `f14be6b` | unit and IT |
| rero | `ci` #2 | `b2ba078` | fakes |
| platform | `ci` #9 | `1ceb1f1` | structure and links |
