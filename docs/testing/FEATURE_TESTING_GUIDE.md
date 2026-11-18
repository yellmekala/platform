# platform: cross-repo feature testing guide

The platform repo owns no service code. It owns what the services share (contracts, Keycloak realm, Compose files,
golden-path scripts) and the **evidence**: `evidence/EVIDENCE_REGISTER.md`. This guide covers the cross-repo view of
the features tested on 2026-11-16 to 2026-11-18. Per-feature tests inside a service are in that repo's guide:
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

## Latest CI runs

| Repo | CI run | Commit | Run type |
|---|---|---|---|
| reconcile-ai | `ci` #66 (main) | `886cc9e` | default build, Trivy gate, UI 29/29 |
| reconcile-ai | `ci` #59 (PR), #60 (main) | `9479cdb` | default build, fakes for RERO |
| ai-gateway | `ci` #28 | `db75e82` | full build, `e2e` job |
| ops-agent | `ci` #7 | `f14be6b` | unit and IT |
| rero | `ci` #2 | `b2ba078` | fakes |
| platform | `ci` #9 | `1ceb1f1` | structure and links |
