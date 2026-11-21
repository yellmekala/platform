# Integration Technical Design Document
## Three-service baseline with conditional RERO

| Field | Value |
|---|---|
| Version | 2.2 draft — 2026-11-19 (agreed fixes 1–8 applied inline; 2.2: D1.3.1 built, ops-agent, console and Alertmanager identities proven (section 2.4), limits table (section 3.1), security matrix extended (section 8), decisions 2 to 4 added) |
| Changelog | 2.2 (2026-11-19): sections 1.1, 1.2 and 9 item 8 changed from planned to built (E-48 to E-53); section 2.1 gains the ops-agent, Alertmanager, viewer and console rows; new 2.4 (auth flows as tested: INT-2, INT-3, GW-1; E-59 to E-61); new 3.1 (limits and where each 429 comes from, E-63); section 8 gains the INT and concurrency tests; section 10 gains decisions 2 to 4 (identity layout, view-only governance, AWS network layer). Verified items only; anything else is marked to be confirmed. 2.1 (2026-11-14): fixes 1–8. |
| Source boundary | Existing capabilities are assertions from platform facts until verified in the evidence register. New integration behavior is proposed. |
| Design order | Q1 EKA, Q2 ai-gateway, Q3 RERO only if retained, Q4 evidence/demo. |

## 1. Architecture

```mermaid
flowchart TB
    user["Analyst / approver / SRE admin"] --> ui["reconcile-ai console"]
    ui --> rec["reconcile-ai — Java system of record"]
    rec -->|"service token: eka-api"| edge["EKA edge"]
    edge --> eka["EKA core / worker"]
    rec -->|"service token: ai-gateway"| gw["ai-gateway — Java governance"]
    gw --> model["model provider"]
    rec -. "conditional: start/poll" .-> rero["RERO — bounded Python graph"]
    rero -. "conditional: read-only run token" .-> rec
    rero -. "conditional: forwarded two-audience token" .-> gw
    keycloak["Keycloak: platform realm"] -. "JWKS / tokens" .-> rec & edge & gw & rero
```

### 1.1 Authority boundaries

| Component | Owns | Must never do |
|---|---|---|
| reconcile-ai | Breaks, evidence, proposals, approvals, policy gate, audit, resolution | Delegate a ledger write or final decision to a model/service. |
| EKA | Document ingestion and owner-isolated retrieval | Know break business semantics or create a proposal. |
| ai-gateway | Chat-completion policy, budgeting, idempotency, ledger, telemetry; from D1.3.1 also tool-call passthrough policy | Authorize business data, retrieve knowledge, make reconciliation decisions, or execute a tool. |
| RERO, conditional | Fixed recommendation workflow and minimal result retention | Write, approve, route, resolve, or reach EKA directly. |
| ops-agent, adjacent | Alert intake (OAuth2-protected), agent loop, its own read-only audited tools, triage email | Call a model provider directly in gateway mode (built, D1.3.1; `GatewayModeConfigTest`). |

### 1.2 ops-agent and the gateway (built, D1.3.1)

ops-agent (incident triage, outside the reconcile-ai request path) called OpenAI directly until D1.3.1, because the gateway had no tool calling. D1.3.1 (built and locally proven 2026-11-19, E-48 to E-53) closes that bypass. Not to be confused with EKA's own triage agent (SQS alarm path, inside the EKA repo): they are different programs.

```mermaid
flowchart LR
    am["Alertmanager"] --> ops["ops-agent: runs loop, executes its own tools"]
    ops -->|"client-credentials JWT, aud ai-gateway, X-Agent-Run-Id"| gw["ai-gateway: policy point, no tool execution"]
    gw --> model["model provider: OpenAI / Bedrock"]
    ops --> tools["read-only, RBAC-checked, audited tools"]
```

Contract: `contracts/gateway/tool-calling.v1.md`. The gateway forwards tool definitions and returns tool calls. ops-agent executes the tools and sends results back as `TOOL` messages. The provider key lives only on the gateway. Decision record: §10 item 1.

`ResolutionCommitService` remains reachable only through the existing approval path. Feature flags for knowledge, gateway, and RERO default to `false`. Integrated demo configuration keeps auto-resolution disabled.

## 2. Identity and trust

### 2.1 Shared realm and audiences

The platform realm uses RS256 because the Java services require it. The following are target contracts and must be proven by S-1/S-3 before reliance.

| Caller → resource | Credential | Required audience | Required claims |
|---|---|---|---|
| Browser → reconcile-ai | User JWT | `reconcile-api` | `tenant_id`, `sub`, roles |
| reconcile-ai → EKA edge | Service JWT | `eka-api` | stable `sub`, permitted role; tenant derives from service identity |
| reconcile-ai → ai-gateway | Service JWT | `ai-gateway` | `tenant_id`, `sub`, `GATEWAY_CONSUMER` |
| ops-agent → ai-gateway (D1.3.1) | Service JWT, client `ops-agent-gateway` | `ai-gateway` | `tenant_id` (`tenant-a`), `azp`, `GATEWAY_CONSUMER`; tool allow-list keyed by `azp` |
| Alertmanager → ops-agent `POST /alerts` | Service JWT, client `ops-alertmanager-tenant-a` (OAuth2 client credentials) | `ops-agent` | `tenant_id`, `OPS_ALERT_SENDER` |
| Operator or tool → ops-agent `GET /runs` | Service JWT, clients `ops-viewer-tenant-a` and `-b` | `ops-agent` | `tenant_id`, `OPS_RUN_VIEWER` |
| Console browser → ai-gateway | User JWT from authorization code + PKCE S256, public client `gateway-console` | `ai-gateway` | `azp=gateway-console`, `tenant_id` (fixed `tenant-a`), one of `SECURITY_AUDITOR`, `RISK_REVIEWER`, `GATEWAY_OPERATOR` |
| reconcile-ai → RERO, conditional | Service JWT | `rero-api` + `ai-gateway` | `tenant_id`, `sub`, `RERO_CALLER`, `GATEWAY_CONSUMER` |
| RERO → reconcile-ai internal, conditional | Run capability JWT | `reconcile-internal` | `tenant_id`, `job_id`, `scope=tools:read`, expiry |

Users are never forwarded. `reconcile-ai` caches service tokens by `(tenant, audience set)` only until shortly before expiry. Secrets are deployment-provided, never logged.

### 2.2 Conditional two-audience exception

Only if RERO is retained, it receives a short-lived service token carrying `rero-api` and `ai-gateway`, then forwards it to ai-gateway because the gateway derives tenant identity from that JWT. This is an explicit v1 exception, not “one audience per service.” Its compensating controls are: short TTL, fixed model/task policy, tenant budget, service-only network egress, and no EKA audience. Token exchange is deferred.

### 2.3 Run capability token

If RERO exists, `reconcile-ai` mints an ES256 run token for one job:

```text
iss=reconcile-ai; aud=reconcile-internal; sub=rero
claims: tenant_id, job_id, scope=tools:read, jti, iat, exp
```

The internal security chain verifies signature, issuer, audience, expiry, scope, matching path job ID, RERO mode, and `RUNNING` job state. The latter is **server-side job-state invalidation**: a terminal or cancelled job rejects tool access. It is not JWT revocation and no deny-list is claimed.

### 2.4 Auth flows as tested (2026-11-19, local, E-59 to E-61)

All three flows use the one `platform` realm (`keycloak/realm-platform.json`, imported unchanged) on a throwaway Keycloak 26.3 with the stub provider. Secrets are read from the environment or the admin API into shell variables and are never printed.

1. **Machine to machine, Alertmanager to ops-agent (INT-2, 13 of 13).** Alertmanager `http_config.oauth2` requests a client-credentials token (`client_secret_file`) and sends it as the bearer on `POST /alerts`. ops-agent (legacy webhook token off, JWT audience `ops-agent`) returns 202 for role `OPS_ALERT_SENDER`; 401 for no token, a garbage token or audience `ai-gateway`; 403 for `OPS_RUN_VIEWER`. A wrong client secret is refused by Keycloak (`unauthorized_client`), so no webhook is sent. The run is stored under the token's tenant and a viewer of another tenant sees none.
2. **Machine to machine, services to ai-gateway and EKA (INT-3, 27 of 27).** Tenant clients and `ops-agent-gateway` get `aud=ai-gateway` and are accepted by `POST /chat`; the same tokens are refused (401) at ops-agent and the EKA edge. A token with `aud=eka-api` is accepted only by the EKA edge, which maps each tenant client to a different pseudonymous owner id. A tenant supplied in an `X-Tenant-Id` header is refused (400). The gateway checks the tool allow-list by client id (`checkHealth` allowed, `dropTable` 403 `TOOL_NOT_ALLOWED`) and writes the token's tenant on the ledger row. reconcile-ai is a token consumer only: its inbound audience `reconcile-api` is not a client of this realm. The RERO scope yields `aud=rero-api` plus `ai-gateway`, which ops-agent refuses by design (its audience is `ops-agent`).
3. **Browser to gateway, authorization code with PKCE (GW-1, 25 of 25).** The console is a public client (standard flow only, S256 required, exact redirect `http://localhost:5173/*`, no direct grants, no service account). The test script performs discovery, authorize with `code_challenge` and `state`, the login form, and the code exchange with `code_verifier` and no client secret. Refused: missing challenge, `plain`, unregistered redirect, wrong verifier, code replay, wrong password, and the password and client-credentials grants on the public client. The three roles are separated on the gateway (auditor reads the ledger and review queue, reviewer the review queue, operator budgets) and none may call `/chat`. CORS allows only the console origin.

Not proven: the console UI in a browser; per-user tenants (the console mapper is fixed to `tenant-a`); token lifetime, TLS and real user stores (`start-dev`). The scripts (`scripts/int/`) need Docker and the three sibling repos and are not in CI.

## 3. Shared conventions

- New contracts use ISO-8601 UTC and decimal-string money values.
- Correlation uses W3C `traceparent`; `reconcile-ai` also persists `jobId`, gateway idempotency key, and `invocationId` when available.
- Logs/traces/metrics contain IDs, sizes, status, and latency only; never prompts, evidence, model text, tokens, or raw sensitive matches.
- No tenant ID is a metric label.
- Contract schemas reside in `platform/contracts/`, have explicit `$id` and version, and are validated by provider and consumer tests. `platform` is a private repo holding contracts, Compose files, docs and evidence. Compose finds the service repos through `RECONCILE_AI_DIR`, `EKA_DIR` and `GATEWAY_DIR`, because the repos live in different folders.
- Caller-side retry of a downstream call is at most **1**, with the same idempotency key, and only if the job deadline still allows it.
- All timeouts, limits, and budgets begin as configuration values and become claimed defaults only after recorded measurement.

### 3.1 Limits and where each 429 comes from (measured locally, E-63)

| Limiter | Setting seen | Behaviour measured | Caller outcome |
|---|---|---|---|
| reconcile-ai investigation start (per tenant) | burst 20, 20 per minute (defaults); pool 2 to 4 threads, queue 50 | N = 25 in one burst: 20 accepted, 5 refused 429 `Retry-After: 3` | break stays `READY_TO_INVESTIGATE`; caller retries after the header |
| EKA edge per user | burst 20, 5 per second, in memory per instance (`EdgeProperties.RateLimit`, ADR-025; shared Redis if configured) | direct burst of 40 parallel searches: 21 x 200 / 19 x 429; 60: 21 / 39; `Retry-After: 1` | knowledge outcome `UNAVAILABLE / RATE_LIMITED`; fail-open continues without procedures, fail-closed fails the job retryably (no model call) |
| ai-gateway per tenant | rate 20 per second, burst 40, concurrency cap | 40 parallel: 11 x 200 / 29 x 429 `TENANT_CONCURRENCY_LIMIT`; 60: 42 / 18 `RATE_LIMITED` | adapter retries once with the same idempotency key (both retried calls succeeded) |
| ai-gateway per agent run | 12 steps, 40 000 tokens (`X-Agent-Run-Id`) | 13th step gave 429 `AGENT_RUN_LIMIT` (E-50, E-53) | ops-agent run `STOPPED/GATEWAY_RUN_LIMIT` |
| EKA client timeout and breaker in reconcile-ai | request timeout 5 s; breaker window 10, 50 percent, open 30 s | core paused: 10 of 10 `TIMEOUT`, then `CIRCUIT_OPEN` for the next 5 without a request | jobs still `SUCCEEDED` to manual review (fail-open) |

These are one-laptop, stub-latency behaviour figures for the default settings, not recommended limits or capacity. Raising reconcile-ai's pool needs the EKA edge limit (or its shared Redis limiter) raised too. Follow-ups listed as in progress elsewhere (retry on EKA 429, full-log and ledger/database leak scan, N = 50 and 100, two tenants, two replicas, real-provider latency) are **to be confirmed**; the proof doc does not show them done.

## 4. Contract A — reconcile-ai to EKA

### 4.1 Permitted operations

`reconcile-ai` calls EKA edge only, using `POST /api/v1/search` and document lifecycle endpoints. It never calls EKA chat, conversations, web fallback, or core directly in gateway mode.

The EKA adapter is `KnowledgeSearchPort` in the application layer with HTTP implementation `EkaKnowledgeClient`. Tenant is read from authenticated job/request context, never accepted as a request field.

### 4.2 Processing flow

```text
validated tenant → mask query → call EKA edge → screen returned hits → truncate safe snippet → return outcome + hits
```

| Outcome | Meaning | Caller behavior |
|---|---|---|
| `ok` | At least one permitted, accepted hit | Supply context as data; record refs separately. |
| `empty` | EKA completed normally with no acceptable hits | Continue without knowledge. |
| `unavailable` | Timeout, 5xx, circuit open, or rate limit | `KNOWLEDGE_FAIL_CLOSED=false` (the only default): continue without knowledge and visibly record degraded context. `true`: the job fails retryably with no proposal. |
| `rejected` | Query or all hits rejected by local policy | Continue according to policy; do not call model with rejected text. |

Knowledge references are labelled “procedure consulted.” They must not enter `citedChunkIds` and cannot satisfy the deterministic break-evidence citation verifier.

### 4.3 Errors

- Authentication/authorization faults are configuration faults: count and return typed unavailable behavior; do not retry blindly.
- Upload validation/quota failures map to a client-safe `reconcile-ai` error.
- Search rate limiting, timeout, `503`, `504`, and circuit open become `unavailable` for that search.
- A document from another tenant appears as not found.

## 5. Contract B — reconcile-ai to ai-gateway

### 5.1 Scope

Q2 migrates one existing model path behind `GATEWAY_ENABLED=false` by default. The integration exposes a `GatewayChatPort` with adapter code that constructs the actual gateway HTTP body and mandatory idempotency header. The port returns either a validated result or a typed gateway outcome.

This is **governed chat-completion egress for the migrated path**. Embeddings and unmigrated paths remain outside the gateway until a future tested cutover.

### 5.2 Request and audit correlation

```text
idempotencyKey = recon:<jobId>:<node>:<attempt>
```

`<attempt>` is the **job-level** attempt number only. It does not change across transport retries of the same call, so a resent request always carries the same key. An `UNKNOWN_OUTCOME` ends the job; a later retry is a new job with a new `jobId`, so a key is never reused for a call whose outcome is unknown. Format to verify in Q2.1: the gateway accepts 8–128 characters from `[A-Za-z0-9._:-]` (`ai-gateway/PLATFORM_FACTS.md`, `ChatController.java`). A UUID `jobId` gives roughly 50–60 characters.

The key is persisted with the job audit record. On success or a gateway error that includes an invocation ID, `reconcile-ai` persists the `jobId → invocationId` mapping. The test reconciles this mapping to gateway ledger data for paths that reach invocation processing.

### 5.3 Actual gateway behavior

Codes and names come from `ai-gateway/PLATFORM_FACTS.md` (read from code, 2026-11-14). Q0.7 and Q0.3 (2026-11-14, gateway `4d7966d` plus `GatewayLedgerIT` in `cdddbac`, stub provider, CI green) confirmed every row below against code and tests (`evidence/inventory/GATEWAY_CAPABILITY_INVENTORY.md`, `evidence/inventory/GATEWAY_TDD_5_3_CONFIRMATION.md`). One row changed in wording (`NO_ELIGIBLE_MODEL`, below) and one is not reachable over HTTP with the shipped catalogue. Q2.2 still re-confirms the table against the consumer tests. "Retry" always means at most 1 caller retry with the same key, within the job deadline (§3).

| Gateway result | Ledger row | reconcile-ai action |
|---|---|---|
| `200` | yes | Validate response and continue the existing application workflow. |
| `200` `status=IDEMPOTENT_REPLAY` | yes (new row, `replayOf`) | Use the returned replay result and record replay metadata. |
| `409 IDEMPOTENCY_IN_PROGRESS` (no `Retry-After`) | no | At most 1 recheck with the same key within the job deadline, after a delay reconcile-ai chooses; never a new key. |
| `409 IDEMPOTENCY_UNKNOWN_OUTCOME` | no new row; the error's `invocationId` is the earlier row | Same as `504 UNKNOWN_OUTCOME`. |
| `503 NOT_SENT`, `RETRYABLE_FAILURE`, `OVERLOADED`, `MODEL_UNAVAILABLE` (`Retry-After` 5, OVERLOADED 1; the gateway already retried inside the call for `RETRYABLE_FAILURE`) | yes | At most 1 same-key retry within the deadline, then typed model-unavailable failure. |
| `429 RATE_LIMITED` (`Retry-After` from the limiter) / `TENANT_CONCURRENCY_LIMIT` (`Retry-After` 1) | no / yes (`NOT_SENT`) | At most 1 same-key retry if `Retry-After` fits the deadline; else typed failure. |
| **`429 BUDGET_BLOCKED`** (`Retry-After` = seconds to window reset) | **yes** | **No retry.** Typed budget failure; job ends, no proposal. |
| `503 GOVERNANCE_UNAVAILABLE` (`Retry-After` 5) | yes | No retry; typed model-unavailable failure, no proposal (budget control down, nothing sent). |
| `504 UNKNOWN_OUTCOME` | yes | Stop; no retry, no failover, no new key; typed unknown outcome; **the job ends**. A retry is a new job. |
| `422 RISK_BLOCKED` / `SENSITIVITY_BLOCKED` | yes | Do not call a weaker model; route to manual review. |
| `422 IDEMPOTENCY_KEY_REUSED` | no | Contract defect; typed failure; no retry. |
| `400`/`401`/`403`/`413`, `502 PROVIDER_CONTRACT_FAILURE`, `503 NO_ELIGIBLE_MODEL` | no / no / no / no, yes, yes (for `NO_ELIGIBLE_MODEL` the row status is `PROVIDER_CONTRACT_FAILURE`, certainty `NOT_EXECUTED`; not reachable over HTTP with the shipped catalogue, UNVERIFIED over HTTP) | Typed configuration/contract failure; no retry. |

Other codes `/chat` can return: `400 INVALID_REQUEST`, `400 MISSING_HEADER`, `401 UNAUTHENTICATED`, `403 FORBIDDEN`; with a registry prompt only, `404 PROMPT_NOT_FOUND` and `500 PROMPT_INTEGRITY_FAILURE`; streaming only, `503 STREAM_CAPACITY` and `504 PARTIAL_STREAM`. reconcile-ai treats them as typed configuration/contract failures, no retry. A `BUDGET_BLOCKED` key is released by the gateway, so "no retry" is reconcile-ai's rule, not the gateway's.

There is no gateway `202` response and no gateway polling contract.

### 5.4 Sensitive-data and budget behavior

Upstream masking is required before a provider-bound request. Gateway policy runs again. The demo uses synthetic values and includes both: a masked request that succeeds under policy and an unmasked detected identifier that is blocked under real-provider policy. Pattern detection has false-negative limits and is not described as complete PII protection.

Budget exhaustion yields a typed failure and no proposal.

**Ledger rule.** Pre-validation means auth or schema rejection only (`400`, `401`, `403`, `413`); those have no ledger row. Budget, risk and sensitivity blocks are policy decisions, and each **must** produce exactly one ledger row. `GatewayLedgerIT` asserts this. The gateway also refuses three codes before the idempotency claim, with no row: `RATE_LIMITED`, `IDEMPOTENCY_IN_PROGRESS` and `IDEMPOTENCY_KEY_REUSED`. They are listed separately and are not called pre-validation.

## 6. Contract C — conditional RERO

### 6.1 Start and lifecycle

Only after Q3 approval, `POST /v1/recommendations` receives `jobId`, masked analyst note, fixed limits, and run token. It does **not** receive a callback URL, tenant ID, break data, or persistent bearer token. RERO uses a configured reconcile-ai internal base URL.

RERO runs the bounded workflow in the API process; no worker claims, queue recovery, or resume behavior exists in v0. A restart causes a safe failed run; reconciliation treats the related job as retryable according to policy.

Idempotency uses `(tenant_id, idempotency_key, canonical_business_input_hash)`. Same key/same canonical input returns the existing run; same key/different input conflicts. Tokens are excluded from the hash.

### 6.2 Internal read-only tools

Allowed endpoints are break summary, evidence list/search, similar-break search, and knowledge search. No endpoint accepts a tenant or arbitrary break identifier; the job row supplies scope. Each call is atomically counted in persistent state against the run tool budget and audited without request arguments.

### 6.3 Result and retention

RERO persists only run metadata, validated recommendation result, counts, timing, gateway invocation IDs, and non-sensitive trace metadata for `RERO_RESULT_TTL`. It does not persist bearer/run tokens, prompts, passages, or raw model output. `reconcile-ai` copies the accepted draft into its own proposal record before RERO purge.

### 6.4 One-way self-check

The graph uses fixed nodes: load context, retrieve, draft, deterministic reference checks, one bounded self-check, done. Citation IDs must be a subset of IDs served by `reconcile-ai`. `PASS` cannot lower any review requirement. `CHALLENGE`, invalid output, invalid citation, timeout, or policy block either fails safely or sends the break to manual review under existing Java policy.

## 7. Failure and cancellation semantics

| Failure | Required outcome |
|---|---|
| EKA unavailable | `unavailable`, no fabricated hit; investigation continues under default `KNOWLEDGE_FAIL_CLOSED=false`. |
| Gateway unknown outcome | Exactly one provider request; the job ends safely; an operator can start a new job (new `jobId`, new key) later. |
| Gateway sensitivity/risk block | Manual review; no fallback to an unapproved model. |
| Gateway budget/governance unavailable | Typed model-unavailable failure; no proposal. |
| RERO unavailable/restart/deadline, conditional | Run/job fails retryably; no proposal. |
| RERO invalid body/citation, conditional | Contract failure; no proposal. |
| RERO self-check challenge, conditional | Existing policy routes to manual review. |
| Cancel/terminal job, conditional | Internal tools reject subsequent run-token calls through required job state. |

## 8. Contract and security test matrix

| Test | Proves | Blocking phase |
|---|---|---|
| `SharedIssuerIT` | Correct issuer/audience acceptance and rejection per resource. | Q0/Q1 |
| `ServiceIdentityGatewayIT` | Service token with gateway audience/role/tenant reaches gateway and has expected identity semantics. | Q0 |
| `KnowledgeTenantIsolationIT` | Exact-text cross-tenant retrieval is impossible. | Q1 |
| `KnowledgeOutcomeIT` | `ok`, `empty`, `unavailable`, and `rejected` remain distinct. | Q1 |
| `KnowledgeNeverCitedTest` | EKA references never validate as break evidence. | Q1 |
| `GatewayContractIT` | Actual synchronous `200`/`409` and error mapping. | Q2 |
| `GatewayUnknownOutcomeIT` | Controlled post-send `504` causes exactly one provider request. | Q2 |
| `GatewayLedgerIT` | Every terminal path reconciles job and gateway evidence; budget, risk and sensitivity blocks each have exactly one ledger row; auth/schema rejections have none. | Q2 |
| `SensitivityBlockIT` | Synthetic masked/unmasked policy scenario is safe and observable. | Q2 |
| `RunTokenIT` / `InternalApiReadOnlyTest` | Conditional RERO capability cannot escape job/read scope or write. | Q3 |
| `scripts/int/int2.sh` | Alertmanager OAuth2 login to ops-agent: 202, 401, 403, wrong secret refused (13 checks, E-59). Local, not in CI. | D1.3.1 follow-up |
| `scripts/int/int3.sh` section A | Audience, tenant, role and `azp` per service; X-Tenant-Id 400; allow-list by client; ledger tenant; EKA owner mapping (27 checks, E-60). Local, not in CI. | D1.3.1 follow-up |
| `scripts/int/int3.sh` section B, `pkce_login.py` | Console authorization code + PKCE, role matrix, PKCE and redirect negatives, CORS (25 checks, E-61). Local, not in CI. | D1.3.1 follow-up |
| `scripts/int4/` (`load.py`, `burst.py`, `leak.py`) | Concurrent investigations N = 10 and 25, each 429 source, fail-open and fail-closed, EKA paused, log leak scan (E-63). Local, not in CI. | Final phase |
| `ToolCallingIT`, `PayloadLeakageIT.toolPayloadsDoNotLeak`, `GatewayModeConfigTest` | Tool-call contract, no tool arguments or results in ledger, logs, metrics or traces; no direct provider URL in gateway mode (E-48, E-49; CI green). | D1.3.1 |
| `ReroKeepCutEval` | Conditional RERO comparison follows committed thresholds and reports counts/interval. | Q3/Q4 |

## 9. Open verification items

1. S-1: exact Keycloak audience mapper behavior for service accounts.
2. S-2: EKA edge service-account owner mapping and isolation.
3. S-3: ai-gateway acceptance/ledger behavior for the service credential actually minted by the realm.
4. Conditional: second Spring Security chain beside existing decoder; RLS binding from run token; exact similar-break tool response fields. **Resolved (PQ1.2.9, 2026-11-19).** The second chain and the run-token RLS binding are proved by `RunTokenIT` (14 tests: user JWT refused on the internal chain, run token refused on every user API, cross-tenant job read is 403). Similar-break fields are fixed by `contracts/rero/internal-similar.v1.json` as exactly `{items:[{breakRef, rootCauseCategory, resolvedAt}]}`, at most 5 items, APPROVED proposals on RESOLVED breaks of the token tenant only, the job's own break excluded (`ReroToolService.similarBreaks`). The earlier draft fields `rootCause` and `resolutionSummary` are not served: no free-text explanation leaves through this tool. New reconcile-ai `SimilarBreaksToolIT` (Testcontainers Postgres) seeds approved, rejected and other-tenant rows and asserts the exact key set, the schema, and that rejected and other-tenant rows and explanation text are absent.
5. Measured: EKA rate-limit behavior under concurrent investigations; timeout/budget defaults. **Resolved for v0 (PQ1.2.9, 2026-11-19); covers V-8.** EKA rate limit: a `429` maps to knowledge outcome `UNAVAILABLE` (`RATE_LIMITED`) and the investigation continues under `KNOWLEDGE_FAIL_CLOSED=false` (`EkaKnowledgeClient`, `EkaKnowledgeClientTest`). No concurrent-load run against a live EKA was done; this is the remaining honest gap, not a blocker, because a limited call degrades to "no procedures". Defaults kept after comparison with measured runs: gateway `request-timeout` 60 s against integrated p95 3825 ms (E-29); RERO `deadline-seconds` 60 against RERO p95 6522 ms (E-32), with no budget overrun or unknown outcome at `max-tool-calls` 8; knowledge `request-timeout` 5 s (EKA rerank, the slow path at p95 1526 ms in D1.2.5, is off by default). No default was changed. Re-tune only if a later measured p95 comes within 2x of a timeout.
6. Q0.7 / Q2.2: gateway capability inventory and every code/name in §5.3.
7. V-6 (`ref/INTEGRATION_TDD.md`): ai-gateway behaviour for a `tenant_id` longer than 64 characters. **Resolved (PQ1.2.9, 2026-11-19).** The gateway rejects it at the door with 401, never truncates or hashes it, so no row can be written under a different tenant. `ClaimShapeValidator` (gateway-api) requires `tenant_id` to be a non-blank string of 1 to 64 characters (the `VARCHAR(64)` ledger column size). Proof: `ConsumerPathHardeningIT` (65 characters gives 401, the value is not echoed, zero ledger rows) and the new boundary test `ClaimShapeValidatorTest` (64 accepted; 65, blank, missing and numeric rejected). API port: gateway-api sets no `server.port`, so it is the Spring Boot default 8080 (matches reconcile-ai `GATEWAY_BASE_URL` default); metrics only on a separate `MANAGEMENT_SERVER_PORT`. ai-gateway `PLATFORM_FACTS.md` section 3 updated.

8. D1.3.1 (**built 2026-11-19**, E-48 to E-53): gateway tool-calling passthrough and ops-agent routing. Done: the `ops-agent-gateway` realm client (E-52); one live `gpt-4o-mini` run through the gateway (E-51, USD 0.000392, 2 steps, 3 tool calls); 403 and 429 mapping against the real gateway (E-53). Still open: Bedrock Converse `toolConfig` against a live model (needs AWS credentials; fake-endpoint proof only, E-62); tuning the run limits (12 steps, 40 000 tokens) after a larger measured run; real-cluster NetworkPolicy apply (tracked separately).
9. Deploying the integration to AWS (**finding, 2026-11-19**): not applyable as-is. The service Terraform roots are independent (reconcile-ai and ai-gateway each create a VPC, EKA expects an existing `vpc_id`), ops-agent has no Terraform, and a shared-VPC platform root does not exist. See decision 4 and `docs/deployment/AWS_SETUP_BILLING_DEPLOYMENT_GUIDE.md`. Kafka/MSK is not deployed (flags off).

## 10. Design decisions

1. **Tool-calling passthrough in the gateway; ops-agent keeps tool execution (D1.3.1).**
   - Decision: the gateway forwards `tools`, returns `toolCalls` and accepts the `TOOL` role on `POST /api/v1/chat` (task class `AGENT_TOOL_STEP`). It never executes a tool. ops-agent runs its own read-only, RBAC-checked, audited tools.
   - Gateway rules: OpenAI and Bedrock (Converse `toolConfig`) mapping; stub provider with scripted tool calls; routing only to tool-capable models (`422 TOOLS_NOT_SUPPORTED` otherwise); per-client tool allow-list (`403`); injection guard and masking on `TOOL` results (indirect prompt injection); semantic cache bypassed; `X-Agent-Run-Id` with a per-run limit of 12 steps and 40 000 tokens (`429 AGENT_RUN_LIMIT`); ledger stores `agent_run_id` plus tool names and counts only, never arguments or results; streaming excluded in v1. ADR in ai-gateway.
   - ops-agent rules: `GatewayChatModel` (a LangChain4j `ChatModel`) with a client-credentials JWT (client `ops-agent-gateway`, audience `ai-gateway`); `model.mode=gateway` is the default and `direct` is for local dev only; the OpenAI key exists only on the gateway; NetworkPolicy egress example; a build test rejects a direct provider URL in gateway mode; ADR-0003 in ops-agent.
   - Rejected: (a) raw OpenAI-compatible passthrough, because governance is weaker (it may come later as a facade over the same policy path); (b) the agent loop inside the gateway, because the gateway is a stateless policy point and the tools need ops-agent's own data access and RBAC.
   - Testing: free on the stub provider (E-48 to E-50, E-53). One live `gpt-4o-mini` run after explicit approval cost USD 0.000392 (E-51). D1.3.1 is built; ops-agent no longer calls OpenAI in the default mode.

2. **Identity layout: one realm, one client per caller and purpose (INT-2, INT-3, GW-1).**
   - Decision: the `platform` realm holds tenant service clients, `ops-agent-gateway`, the Alertmanager and viewer clients, and the public `gateway-console` client. Every token names exactly one audience per service; roles decide the action. Machine callers use client credentials; the browser uses authorization code with PKCE S256. Secrets are environment variables (names: `KC_ADMIN_PASSWORD`, `KC_SVC_TENANT_A_SECRET`, `KC_SVC_TENANT_B_SECRET`, `KC_OPS_AGENT_GATEWAY_SECRET`); `ops-*` secrets are generated by Keycloak.
   - Rejected: one realm per service (more issuers and JWKS to run, no gain at this scale); shared static keys (cannot be revoked per caller, never expire); a static bearer file for Alertmanager (simple, but shared and non-expiring); a single shared client (every token valid everywhere).
   - Cost: a wrong audience mapper widens every service at once, so INT-3 tries every token on every door. Alertmanager now depends on Keycloak: if it is down no alert is sent; a Keycloak-independent watchdog route is **to be confirmed** (not built here).
   - Testing choice: scripted PKCE instead of a browser test (headless, tests the realm and role rules, not the screens); the compose `int` stack is a local proof, not CI, because it needs Docker and three sibling repos.

3. **View-only governance (NFR-21).**
   - Decision: each repo carries `AI_USE_POLICY.md`, a README section, and a unique canary marker; source files carry a three-line copyright, SPDX `LicenseRef-Proprietary` and canary header (EKA: 267 source files; the evaluation corpus file `RetryPolicy.java` is excluded on purpose because questions cite its text and line numbers). A view-only proprietary `LICENSE` is in every repo (committed in two, uncommitted in four on 2026-11-19). robots.txt on the showcase site disallows named AI crawlers. The gitleaks config allows only the fake JWT examples under `contracts/rero/examples/`.
   - Rejected: blocking all crawlers (hides the portfolio from recruiters). These are notices and detection aids; no technical enforcement is claimed. Hybrid public-portfolio versus per-file headers is an open owner decision.

4. **AWS network layer (open decision, owner).**
   - Options A (four stacks, one VPC each), B (new shared-VPC root, not written, **to be confirmed** on LocalStack first) and C (EKS with the Helm and Kustomize assets) are in the AWS guide section 5; the recommendation there is B on ECS Fargate with A as fallback. Nothing has been applied.
