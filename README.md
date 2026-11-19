# platform (private)

Integration home for the four-repo platform. It owns no service code. It holds what the services share:

| Folder | Holds |
|---|---|
| `docs/` | The baseline BRD, TDD and implementation plan (v2.1). There is one baseline; corrections are edited inline, never appended. |
| `contracts/` | JSON Schemas for cross-service contracts, validated by provider and consumer tests. |
| `compose/` | `compose.yaml`, which includes each service repo's own Compose file by path. |
| `evidence/` | `EVIDENCE_REGISTER.md` and spike results. A claim with no row is not used. |
| `scripts/` | Read-only helpers, for example `check-repos.sh`. |

## Service repos

The repos sit in different folders, so nothing here uses relative `../` paths or submodules. Set the paths once:

```bash
cp .env.example .env              # then edit the three *_DIR values
scripts/check-repos.sh            # prints HEAD and PLATFORM_FACTS.md status per repo
docker compose --env-file .env -f compose/compose.yaml config
```

| Variable | Repo | Role |
|---|---|---|
| `RECONCILE_AI_DIR` | reconcile-ai | Java system of record |
| `EKA_DIR` | enterprise-knowledge-assistant | Python retrieval |
| `GATEWAY_DIR` | ai-gateway | Java chat-completion governance |

RERO is conditional Q3 work and has no variable until the Q2 review approves it.

## Done: D1.3.1 gateway tool calling

ai-gateway forwards tool definitions and returns tool calls, and never executes a tool. ops-agent routes every model step through the gateway (ledger, budget, routing, injection guard) in `gateway` mode, now the default, and keeps executing its own read-only, audited tools; it holds no OpenAI key. Done locally on 2026-11-19 (CI green on ai-gateway, ops-agent and platform, 2026-11-19). Evidence: E-48 to E-52 in `evidence/EVIDENCE_REGISTER.md`. A live gpt-4o-mini run cost USD 0.000392.

- Contract: [`contracts/gateway/tool-calling.v1.md`](contracts/gateway/tool-calling.v1.md)
- Proof, gateway: `docs/proof/d1-3-1-tool-calling-e2e-2026-11-19.md` in ai-gateway
- Proof, ops-agent: `docs/proof/d1-3-1-gateway-mode-e2e-2026-11-19.md` in ops-agent
- Design: `docs/TDD.md` section 10; plan: `docs/IMPLEMENTATION_PLAN.md` section 7.1

Still open: live Bedrock tool calling (needs AWS), real-cluster NetworkPolicy apply, ops-agent 403/429 mapping against the real gateway, full-stack login test (INT-3), Alertmanager oauth2 login (INT-2).

## Status (2026-11-15)

| Q0 item | State |
|---|---|
| Q0.0 repo skeleton, Q0.1 facts files committed in all three repos | done (reconcile-ai facts refreshed for `0393997` in Q0.3) |
| Q0.4 EKA doc corrections | done (EKA `3ae3100`, pushed) |
| Q0.2 ai-gateway doc corrections, Q0.7 gateway capability inventory | committed in ai-gateway (`8f5b627`, `4d7966d`); inventory copied to `evidence/inventory/`; gateway CI green on `4d7966d` |
| Q0.3 reconcile-ai doc corrections | done (reconcile-ai PR #9, `a721fb3`, CI green); private BRD/TDD annotated (not in git) |
| S-1, S-2, S-3 spikes | **pass**, see `evidence/spikes/` |
| §5.3 gateway confirmation, `GatewayLedgerIT` | merged into `docs/TDD.md` §5.3 (gateway `cdddbac`, CI green) |
| S-3 readiness, consumer contract and v1 schemas | gateway `89db71d`, `4c6b5c8` (`ci` #23, `image` #11 green); schemas copied to `contracts/gateway/` |
| **Q0 gate** | **closed 2026-11-15**: all three repos committed and clean (`scripts/check-repos.sh` OK), CI green. Next: Q1 |

Spikes run locally with `scripts/spikes/up.sh`, then `s1.sh`, `s2.sh`, `s3.sh`, then `down.sh`. They need the three `*_DIR` paths and the `KC_*` dev secrets in `.env`. The integration flags (`KNOWLEDGE_ENABLED`, `GATEWAY_ENABLED`) default to `false`, and `KNOWLEDGE_FAIL_CLOSED` defaults to `false`.

## Golden path (Q4.2)

One local stack for the integrated demo. **It is PAID:** the gateway calls OpenAI (`gpt-4o-mini`) with a default tenant cost ceiling of 0.50 USD. Get approval before running.

```bash
bash scripts/golden/up.sh                      # Keycloak, EKA edge, ai-gateway, reconcile-ai
pwsh scripts/golden/golden-path.ps1            # demo 1: happy path
pwsh scripts/golden/golden-path.ps1 -EkaDown   # demo 2: EKA stopped on purpose
bash scripts/golden/down.sh
```

| Service | Port |
|---|---|
| Keycloak (platform realm) | 8190 |
| EKA edge | 8080 |
| ai-gateway | 8280 |
| reconcile-ai | 8085 |
| reconcile-ai Postgres | 5433 (EKA's database holds 5432) |

The provider key goes in the git-ignored `.env` only. Logs and runtime state go in `.golden/`, which is git-ignored. Results: `reconcile-ai/docs/proof/q4-platform-golden-path-2026-11-18.md` (E-28).

## Test evidence (latest)

Cross-repo view of what was tested on 2026-11-16 to 2026-11-18. Each feature has a row in [`evidence/EVIDENCE_REGISTER.md`](evidence/EVIDENCE_REGISTER.md); per-service detail is in each repo's `docs/testing/FEATURE_TESTING_GUIDE.md`.

| Feature | How it was tested | Result | Evidence |
|---|---|---|---|
| Knowledge pre-step (Q1.1 to Q1.5) | reconcile-ai unit and IT, stub EKA from its OpenAPI | 166 unit / 193 IT green; CI #52 | E-25 |
| EKA tenant isolation (Q1.6) | `RealEkaIsolationIT` vs real EKA edge (free) | 3/3; tenant B EMPTY, 404, not listed | E-26 |
| EKA concurrency (Q1.7) | 10 parallel lookups | 10/10 OK, 199 to 380 ms, one laptop | E-26 |
| Gateway governance (Q2.3 to Q2.6, ledger, per-tenant, rate limit) | ITs on a schema-checked fake gateway, real Redis | one request on unknown outcome; 40 concurrent: 10 allowed | E-18, E-19, E-21, E-22 |
| Live gateway run (Q2.7) | One call, real gateway to OpenAI; paid, approved | 719 in / 111 out tokens, $0.00017445 | E-27, [P3](docs/testing/FEATURE_TESTING_GUIDE.md#p3-live-gateway-run-q27) |
| Card-masking fix | Found by the golden path; 2 new unit tests | Refused at cost 0, fixed; 168 unit / 193 IT | E-28 |
| Flaky recovery-sweep test | CI #54 failure, test config fix | #58 green | E-26 |
| Golden path and EKA-down demo (Q4.2, Q4.5) | Real four-service stack, two demos; paid, approved | Both RESOLVED, audit valid; $0.00023460, $0.00018810 | E-28, [P4](docs/testing/FEATURE_TESTING_GUIDE.md#p4-golden-path-and-eka-down-demo-q42-and-q45) |
| Integrated evaluation (Q4.3) | 28 labelled cases, baseline vs integrated; paid, approved | Root cause 27/28 both; route 19/28 vs 24/28 | E-29, [P5](docs/testing/FEATURE_TESTING_GUIDE.md#p5-integrated-evaluation-q43) |
| Knowledge ablation (Q4.3) | Same cases, knowledge off; paid, approved | Route 24/28 = baseline; p = 0.375 | E-30, [P6](docs/testing/FEATURE_TESTING_GUIDE.md#p6-knowledge-ablation-q43) |
| Claim map (Q4.4) | Claim-to-register review | 23 claims; 5 fixed, 1 labelled unbacked | [claim map](docs/proof/q4-4-claim-map-2026-11-18.md) |
| RERO Q3.1 to Q3.6, fakes | reconcile-ai ITs, rero pytest, contract schemas | 197 unit / 224 IT; rero 143 tests; budget 5 of 30 | E-31, [P8](docs/testing/FEATURE_TESTING_GUIDE.md#p8-rero-q31-to-q36-across-three-repos) |
| Q3.7 RERO keep/cut evaluation | Paid, approved, real gateway, 28 cases, same day | **CUT**: C1-C3 fail (root cause 26/28 vs 28/28), C4-C6 pass; $0.0145 | [P9](docs/testing/FEATURE_TESTING_GUIDE.md#p9-q37-rero-keepcut-evaluation) |
| Relevance filter re-measure (PQ1.2.4) | 28 cases x 3 runs, `min-score` 0.60; paid, approved | Route 21/28 (75.0%) each run vs 19/28 unfiltered, 24/28 baseline; partial help, not significant; corpus reseeded | E-36, [P11](docs/testing/FEATURE_TESTING_GUIDE.md#p11-pq11-and-pq124-results-2026-11-18) |
| Real gateway, per-tenant realm clients (PQ1.1.1, PQ1.1.2) | `RealGatewayIT`, `RealGatewayPerTenantIT` on the local stack (free) | Passed; cross-tenant read denied both ways | E-20, E-34 |
| Key-free golden path and EKA-down (PQ1.1.6) | `PlatformGoldenPathIT`, `PlatformEkaDownIT` in the default build | Both pass; reconcile-ai 211 unit / 250 IT locally; CI after push | E-35 |
| UI specs, Trivy gate, ai-gateway, EKA, ops-agent (PQ1.1.3, D1.1.3 to D1.1.7, PQ1.1.7 to PQ1.1.9) | CI runs and local drills | UI 24/24 then 29/29; Trivy gate green; recovery, response-field and drill tests green; EKA hand scoring 44/44 | E-33, E-37 to E-43 |
| Q4.6 AWS deploy-record-destroy | LocalStack only so far | pending real AWS credentials | [P10](docs/testing/FEATURE_TESTING_GUIDE.md#p10-q46-aws-deploy-record-destroy) |

| Repo | CI run | Commit |
|---|---|---|
| reconcile-ai | `ci` #66 (main, Trivy gate, UI 29/29); earlier #59, #60 (RERO on fakes) | `886cc9e` |
| ai-gateway | `ci` #28 and `image` (main, e2e job) | `db75e82` |
| ops-agent | `ci` #7 | `f14be6b` |
| EKA | CI run 44298803444 | `f2ce37e` |
| rero | `ci` #2 (fakes) | `b2ba078` |
| platform | `ci` #9 | `1ceb1f1` |

Limits: live rows are one run on one laptop with synthetic cases (n = 28), not benchmarks. Guide, including how to read
the register: [docs/testing/FEATURE_TESTING_GUIDE.md](docs/testing/FEATURE_TESTING_GUIDE.md).

## License and AI use

No open-source license is granted: all rights reserved. Use of this repository for AI or ML training, AI-based analysis or reproduction, or inclusion in datasets is not permitted without written permission: see [AI_USE_POLICY.md](AI_USE_POLICY.md).

Canary: `platform-canary-6e20454ee1ce4d5ca56c` (a unique marker used to detect copies of this repository; see [AI_USE_POLICY.md](AI_USE_POLICY.md)).
