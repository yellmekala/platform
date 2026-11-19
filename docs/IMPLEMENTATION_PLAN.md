# Final Integration Implementation Plan
## Q0 truth baseline → Q1 knowledge → Q2 governance → conditional Q3 RERO

| Field | Value |
|---|---|
| Version | 2.1 draft — 2026-11-14 (agreed fixes 1–8 applied inline) |
| Rule | No stage begins before the preceding gate passes. |
| Default | All new integration paths are feature-flagged off. |

## 1. Working rules

1. Build a vertical increment, run its named test, exercise one intended failure, then continue.
2. Use fakes/stubs in CI and synthetic data everywhere. Live-provider runs are opt-in and excluded from CI.
3. Put source commit, command, date, output, and CI artifact in the evidence register before making a built claim.
4. Treat client contracts as immutable until consumer/provider contract tests pass.
5. Do not add RERO merely to demonstrate another language. It is conditional after Q2.
6. Do not claim centralized AI egress: the Q2 claim is governed chat-completion egress for migrated paths.

## 2. Stage overview

```mermaid
flowchart LR
  q0["Q0: truth + identity spikes"] --> q1["Q1: EKA knowledge"]
  q1 --> q2["Q2: ai-gateway consumer"]
  q2 --> review["Q2 review / set RERO rule"]
  review --> q3["Q3: RERO only if kept"]
  q2 --> q4["Q4: demo/evidence"]
  q3 --> q4
```

| Stage | Outcome | Portfolio value |
|---|---|---|
| Q0 | Contracts and claims match evidence; identity viability proven. | Credibility. |
| Q1 | Java system-of-record uses tenant-isolated Python retrieval safely. | RAG integration and security. |
| Q2 | Existing Java model path uses Java governance gateway safely. | Core Java AI Integration story. |
| Q3 | Optional Python recommender is measured, bounded, and either retained or cut. | Additional cross-language orchestration evidence. |
| Q4 | Reproducible Compose demo, evaluation evidence, concise documentation. | Recruiter/hiring-manager proof. |

## 3. Q0 — establish the truth

### 3.1 Documentation and evidence

| ID | Deliverable | Done when |
|---|---|---|
| Q0.0 | Private `platform` repo skeleton. | Repo holds `contracts/`, `compose/`, `docs/`, `evidence/`. Compose finds the service repos only through `RECONCILE_AI_DIR`, `EKA_DIR` and `GATEWAY_DIR` (the repos are in different folders; no relative `../` paths, no git submodules). `.env.example` is committed; `.env` is ignored. |
| Q0.1 | Commit each repository’s platform facts file. | Facts are versioned and link to the inspected code revision. |
| Q0.2 | Correct API/error/idempotency statements in existing service docs. | Gateway says synchronous `200`/`409`, no gateway polling; algorithms/ports/status wording matches code. |
| Q0.3 | Correct reconciliation documentation. | Topic names, circuit-open path, auto-resolution configuration, money response shape, and test-count claims match code/evidence. |
| Q0.4 | Correct EKA documentation. | Endpoint list, test counts, browser-test status, owner isolation, and rerank-score limit are accurate. |
| Q0.5 | Publish evidence register. | Every built claim used in project materials has repo, commit, command/test, date, artifact, and `CI green`/`local pass`/`doc only` status. |
| Q0.6 | Replace patch-at-end docs. | The final BRD/TDD/plan are a single baseline; no revision section overrides earlier text. |
| Q0.7 | ai-gateway capability inventory. | For each capability Q2 needs (chat `200`/`409`, idempotency key, `UNKNOWN_OUTCOME`, budget, risk, sensitivity, ledger lookup), record: built yes/no, source file, test name and a local or CI run. **Decision rule:** if budget or sensitivity is not built, either shrink Q2 to Q2.1–Q2.4 on the stub provider (Q2.5/Q2.6 move to Q4 backlog) or make that gateway work a Q2 prerequisite in the ai-gateway repo. **Read from gateway code on 2026-11-14:** budget (`BUDGET_BLOCKED` 429, `GOVERNANCE_UNAVAILABLE` 503), risk/sensitivity (`RISK_BLOCKED`, `SENSITIVITY_BLOCKED` 422) and `UNKNOWN_OUTCOME` exist (`ai-gateway/PLATFORM_FACTS.md` §2, §8), so the plan keeps Q2.1–Q2.7. This becomes final only after Q0.7 re-runs the budget/sensitivity tests. |

### 3.2 Blocking spikes

| ID | Question | Pass criterion | Fallback / response |
|---|---|---|---|
| S-1 | Can service-account scopes produce exact expected audiences? | Two synthetic tenant clients yield EKA-only, gateway-only, and conditional RERO+gateway tokens; every service accepts only intended tokens. | Dedicated target clients or EKA API-key mode; document the selected design. |
| S-2 | Does EKA edge map service account identity to stable owner isolation? | Tenant A upload/search succeeds; Tenant B receives no result and A’s document ID is not accessible. | Private EKA API-key mode per tenant, with lost edge protections stated. |
| S-3 | Does ai-gateway accept the actual service credential and attribute tenant usage correctly? | A gateway-only service token has required role/tenant and produces expected gateway response/ledger semantics. | Fix realm mapper/roles/configuration; do not begin Q2 on assumptions. |

**Q0 gate:** platform repo exists (Q0.0), gateway inventory recorded with its decision (Q0.7), all evidence claims are classified, S-1/S-2/S-3 results recorded with redacted decoded claims, and each repository’s own CI is green on the cited revision.

## 4. Q1 — EKA knowledge integration

| ID | Increment | Done when |
|---|---|---|
| Q1.1 | Platform realm, tenant-ID validation, `ServiceTokenProvider`. | Caching/refresh/failure tests pass; secrets come from environment. |
| Q1.2 | `KnowledgeSearchPort`, `KnowledgeHit`, `EkaKnowledgeClient`. | Stub contract test validates EKA request, response, and error mapping. |
| Q1.3 | Query masking and returned-hit screening. | Synthetic sensitive query is masked on the wire; suspect hit is rejected without logging content. |
| Q1.4 | Explicit knowledge outcomes and one failure-policy flag, `KNOWLEDGE_FAIL_CLOSED`, default `false` (fail-open). | `ok`, `empty`, `unavailable`, `rejected` are separately tested and visible; one test per flag value. |
| Q1.5 | Read-only `searchKnowledge` tool and admin document endpoints. | Role, audit, cross-tenant 404, and no-EKA-chat architecture tests pass. |
| Q1.6 | Core Compose profile and real EKA negative isolation test. | Tenant A/B test passes with edge/core, not only mocks. |
| Q1.7 | Concurrency/rate-limit measurement. | Result is recorded; limits remain configurable rather than asserted as capacity. |

**Failure demo:** stop EKA edge; with the default `KNOWLEDGE_FAIL_CLOSED=false` the investigation proceeds and visibly records `unavailable`.

**Q1 gate:** identity, tenant isolation, knowledge outcome, masking, and no-citation tests pass; a three-minute synthetic demo works.

## 5. Q2 — reconcile-ai through ai-gateway

| ID | Increment | Done when |
|---|---|---|
| Q2.1 | `GatewayChatPort` for one existing model path; `GATEWAY_ENABLED=false`. | Fake-gateway adapter test validates request, service token, and idempotency-key format `recon:<jobId>:<node>:<attempt>` against the gateway’s actual rule (8–128 chars, `[A-Za-z0-9._:-]`, `ChatController.java`); the key is identical across transport retries. |
| Q2.2 | Actual gateway response/error matrix. | `200`, `409`, retryable unavailable, budget, risk/sensitivity, and configuration outcomes map to typed application behavior; no imagined `202` path exists. Every gateway code/name in TDD §5.3 is confirmed against gateway code and tests here. |
| Q2.3 | Unknown-outcome safety. | `GatewayUnknownOutcomeIT` proves controlled post-send `504` (and `409 IDEMPOTENCY_UNKNOWN_OUTCOME`) causes exactly one provider request, no retry/failover/new key, and ends the job; a later retry is a new job with a new `jobId`. |
| Q2.4 | Ledger correlation. | `GatewayLedgerIT` reconciles `jobId → idempotencyKey → invocationId` with gateway evidence for every terminal path, and asserts exactly one ledger row for budget, risk and sensitivity blocks. Only auth/schema rejections (and the gateway’s refused-before-claim codes) have no row. |
| Q2.5 | Sensitive-data policy demo. | Synthetic masked input succeeds under policy; unmasked detected card/IBAN/national ID is blocked, has one ledger row, and reaches manual review. |
| Q2.6 | Budget policy. | Exhausted budget produces typed failure and no proposal. |
| Q2.7 | Opt-in provider evidence. | One approved live run records configuration and redacted ledger evidence; it does not run in CI. |

**Q2 gate:** Q2.1–Q2.6 pass; `GatewayUnknownOutcomeIT` is blocking; evidence supports the governed-chat-completion claim.

### Q2 review gate

Stop and review before RERO. Confirm that Q1/Q2 demo value is already sufficient, that no security/control gap remains, and that RERO’s purpose is more than language variety.

Before any Q3 code, commit `RERO_EVALUATION_RULE.md` or an equivalent section with date and commit SHA. It must specify:

- the 28 fixed cases and their expected valid evidence;
- valid-citation non-regression rule;
- maximum cost-per-case ceiling;
- maximum p95 latency ceiling;
- zero allowed policy/isolation regressions;
- absolute-count and confidence-interval reporting method; and
- decision owner and no-post-hoc-change rule.

## 6. Q3 — conditional RERO experiment

Start only if the Q2 review approves it and the committed rule exists.

| ID | Increment | Done when |
|---|---|---|
| Q3.1 | Schemas, same-process FastAPI skeleton, config validation, probes, CI. | Provider/consumer schemas validate examples; no worker/recovery claim exists. |
| Q3.2 | Service JWT, run-token verifier, internal read-only API and RLS scope. | Wrong audience/job/state/scope and cross-tenant tests fail safely. |
| Q3.3 | Idempotent run persistence and TTL purge. | Canonical business-input fingerprint test passes; credentials/prompts are never persisted. |
| Q3.4 | Fixed graph with fake model and atomic tool budget. | Linear-node, deadline, invalid-citation, and no-payload-log tests pass. |
| Q3.5 | Result pull, deterministic citation validation, one-way self-check. | `CHALLENGE` sends manual review; no RERO path can resolve or write. |
| Q3.6 | Optional gateway adapter. | Same-key retry rules and `UNKNOWN_OUTCOME` "exactly one provider request" behavior pass against fake gateway. |
| Q3.7 | Evaluate and decide. | Publish absolute counts, confidence intervals, failures, routes, cost, latency, valid citations, and keep/cut decision. |

**Cut rule:** if any committed criterion fails, disable RERO, publish the result, and retain the Q1/Q2 three-service platform as the final project.

## 7. Q4 — portfolio evidence and demo

| ID | Deliverable | Done when |
|---|---|---|
| Q4.1 | Minimal console support. | Knowledge state and gateway execution metadata are visible; RERO view only if retained. |
| Q4.2 | Phase-specific Compose golden path. | Base path covers Q1/Q2; RERO is an optional profile, not a prerequisite. |
| Q4.3 | Evaluation report. | Configuration, sample size, counts, interval, failures, and limits are published honestly. |
| Q4.4 | README and architecture diagram. | Status labels distinguish implemented, planned, and cut; every claim maps to evidence. |
| Q4.5 | Two short demos. | Golden path plus deliberate failure: EKA unavailable or gateway unknown outcome/sensitivity block. |
| Q4.6 | Optional cloud session. | Only after local proof; deploy, record evidence, and destroy resources. |

### 7.1 D1.3.1 — gateway tool calling and ops-agent routing (in progress, 2026-11-19)

Closes the ops-agent bypass: every agent model step goes through the gateway (ledger, budget, routing, guards). Contract: `contracts/gateway/tool-calling.v1.md`. Design: `docs/TDD.md` §1.2 and §10. Tracker row: D1.3.1.

| Step | Work | Done when |
|---|---|---|
| D1.3.1.1 | ADR in ai-gateway (passthrough, no execution; rejected: raw OpenAI-compatible passthrough, agent loop in the gateway). | ADR merged before code. |
| D1.3.1.2 | Gateway core and API: `tools`, `toolCalls`, `TOOL` role, `TaskClass.AGENT_TOOL_STEP`, validation (`INVALID_TOOLS`), `finishReason`, streaming rejects `tools`. | Contract examples validate; 400 cases covered. |
| D1.3.1.3 | Providers: OpenAI and Bedrock (Converse `toolConfig`) mapping; stub scripted tool calls; routing to tool-capable models (`422 TOOLS_NOT_SUPPORTED`). | Stub scripts a multi-step run; mapping unit tests for both providers. |
| D1.3.1.4 | Governance: per-client tool allow-list (`403`), injection guard and masking on `TOOL` results, cache bypass, `X-Agent-Run-Id` limits (12 steps, 40 000 tokens, `429`), ledger `agent_run_id` with tool names and counts only. | ITs for each rule; `PayloadLeakageIT` shows no arguments or results in ledger, logs, metrics or traces. |
| D1.3.1.5 | Gateway tests: contract schema, allow-list, limits, indirect-injection case, replay and idempotency with tools. | Gateway `mvnw verify` green on the stub. |
| D1.3.1.6 | ops-agent adapter: `GatewayChatModel`, client-credentials JWT (client `ops-agent-gateway`, audience `ai-gateway`), `model.mode=gateway` default, `direct` for local dev only; ADR-0003. | Scripted triage run passes through a fake or stub gateway. |
| D1.3.1.7 | ops-agent egress: provider key only on the gateway, NetworkPolicy egress example, build test rejecting a direct provider URL in gateway mode. | Build test fails on a direct URL and passes on the gateway URL. |
| D1.3.1.8 | ops-agent tests and platform realm client. | Tool-call loop, step-limit and budget `429` handling, no-key-in-gateway-mode tests green. |
| D1.3.1.9 | Docs and proof: update status tracker, evidence register (new row, no edits to history rows), README, proof note with stub run output. | Every claim maps to a register row. |
| D1.3.1.10 | Optional live check: one `gpt-4o-mini` triage run through the gateway (about 0.003 USD). | Only after explicit approval; ledger rows reconcile to the run. |

Cut order inside D1.3.1: step 10 first. Bedrock live testing stays parked until AWS credentials exist.

## 8. Protected scope and cut order

Never cut: identity audience tests, cross-tenant tests, EKA outcome distinction, unknown-outcome "exactly one provider request" test, evidence citation validation, maker-checker boundary, or evidence register.

Cut in this order: cloud deployment, broad UI work, live provider run, RERO gateway adapter, then RERO itself. Do not cut Q2; it is the core Java AI integration outcome.

## 9. Claims by completed stage

| Completed stage | Defensible claim |
|---|---|
| Q0 | Documentation and CI evidence match the cited code revisions; identity assumptions are either proven or replaced by recorded fallback. |
| Q1 | Java reconciliation workflow retrieves tenant-isolated Python knowledge safely and makes degraded retrieval visible. |
| Q2 | A Java workflow uses governed chat-completion calls with idempotency, budget/error handling, ledger correlation, and safe unknown-outcome behavior. |
| Q3, if kept | A bounded Python recommender is controlled by Java authority and was retained based on a predeclared, project-specific comparison. |
| Q4 | The enabled platform runs reproducibly with synthetic data, tests, evidence, and a concise failure-aware demo. |
