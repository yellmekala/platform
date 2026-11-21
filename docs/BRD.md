# Integration Business Requirements Document
## reconcile-ai, EKA, ai-gateway, and conditional RERO

| Field | Value |
|---|---|
| Version | 2.2 draft — 2026-11-19 (agreed fixes 1–8 applied inline; 2.2 updates D1.3.1 from planned to built, adds FR-05, FR-29, NFR-20, NFR-21 and AC-14 to AC-19 for the INT-2, INT-3, GW-1, INT-4 and governance work; changelog below) |
| Status | Design baseline. Only items explicitly evidenced in `EVIDENCE_REGISTER.md` may be described as built. |
| Data | Synthetic demonstration data only. |
| Delivery baseline | Q0–Q2: reconcile-ai, EKA, and ai-gateway; D1.3.1 adds ops-agent through the gateway. RERO was conditional Q3 work and was CUT on 2026-11-18 (E-32); it stays disabled. |
| Changelog | 2.2 (2026-11-19): FR-26 to FR-28 and AC-11 to AC-13 changed from Planned to built locally with CI green (E-48 to E-53); FR-05, FR-29 (identity proof, E-59 to E-61); NFR-20 (behaviour under concurrent load, E-63); NFR-21 (view-only licence, AI-use policy, canaries); AC-14 to AC-19; scope and risks updated (AWS not applyable as-is). 2.1 (2026-11-14): fixes 1–8. |

## 1. Product statement

The platform demonstrates a regulated reconciliation workflow in which Java owns business state and decision authority. `reconcile-ai` retrieves tenant-isolated procedure context from EKA and routes one existing model path through ai-gateway. The model may draft a recommendation; deterministic Java code validates evidence, applies policy, and requires a separate human approver before resolution.

RERO is not part of the baseline product. It is a bounded Python recommendation experiment, enabled only after Q1–Q2 succeed and retained only if its predeclared evaluation rule is met.

## 2. Problems addressed

| ID | Problem | Required outcome |
|---|---|---|
| P1 | Existing services have separate identity arrangements and no downstream service identity. | A shared local realm and tenant-scoped service calls are proven by spikes and negative audience tests. |
| P2 | Investigations cannot use governed procedure knowledge. | `reconcile-ai` can retrieve only the requesting tenant's EKA knowledge as context. |
| P3 | Direct chat-completion calls bypass ai-gateway governance. | One existing `reconcile-ai` model path is routed through ai-gateway with safe error semantics and ledger correlation. |
| P3a | The ops-agent incident agent called the model provider directly, because the gateway could not carry tool calls. Its steps had no ledger, budget or guards. | Built D1.3.1 (2026-11-19, E-48 to E-53): every model call from the agent goes through ai-gateway (audited, budgeted, guarded); gateway mode is the default and the agent holds no provider key. |
| P5 | Alert intake, the gateway console and the services' limits had no proven identity or load behaviour across the shared realm. | Proven locally on 2026-11-19: Alertmanager logs in with OAuth2 (E-59), tokens are accepted only at their own service (E-60), the console signs in with PKCE (E-61), and concurrent investigations degrade safely (E-63). |
| P4 | A second orchestration runtime may add complexity without value. | RERO is evaluated against existing modes and cut if it fails its predeclared rule. |

## 3. Objectives

| ID | Objective | Success evidence |
|---|---|---|
| O1 | Prove tenant-safe cross-service retrieval. | Tenant B cannot retrieve Tenant A’s uploaded text through `reconcile-ai`. |
| O2 | Preserve authority boundaries. | Only the existing resolution path can resolve; no internal RERO route changes business state. |
| O3 | Govern a real Java model path. | A `jobId → invocationId` mapping reconciles paths that reach gateway invocation processing. |
| O4 | Handle ambiguous model outcomes safely. | A post-send `504 UNKNOWN_OUTCOME` creates exactly one provider request and no automatic retry/failover. |
| O5 | Make degraded knowledge visible. | Each search records exactly one result: `ok`, `empty`, `unavailable`, or `rejected`. |
| O6 | Keep claims defensible. | Every built claim used in a demo, README, CV, or interview has evidence-register provenance. |

## 4. Scope

### 4.1 Baseline scope: Q0–Q2

- One Keycloak realm for local integration, with audience validation and tenant claims proven by spikes.
- Tenant service identity from `reconcile-ai` to EKA edge and ai-gateway; user tokens are never forwarded.
- `KnowledgeSearchPort` and EKA document/search operations through `reconcile-ai`.
- Query masking, hit screening, knowledge outcome tracking, timeout, circuit breaker, and tenant-isolation tests.
- One existing `reconcile-ai` chat-completion path through ai-gateway, behind a disabled-by-default flag.
- Gateway idempotency/error mapping, budget handling, `UNKNOWN_OUTCOME` handling, and `jobId → invocationId` audit correlation.
- Local Compose profiles, contract tests, and synthetic-data demo evidence.

### 4.2 Conditional scope: Q3

RERO may be built only after the Q2 review gate and after the RERO keep/cut thresholds are committed with date and source commit. If built, it is a same-process FastAPI/LangGraph service that:

- reads one running job only through a short-lived, read-only capability token;
- uses fixed graph nodes and bounded tool/model-call limits;
- cannot write, approve, route, or resolve;
- persists the minimum polling result for a documented TTL; and
- remains disabled by default.

### 4.3 Out of scope

- Automatic resolution in integrated demo configuration.
- A shared database, shared library, or merged build.
- EKA chat, conversation, web fallback, or direct RERO-to-EKA access.
- Model-selected tools, graph cycles, or human interrupt inside RERO v0.
- Kafka/event-driven recommendation solely for this integration.
- A production cloud deployment, availability claim, or real-data demonstration. The four service Terraform roots are independent (reconcile-ai and ai-gateway each create a VPC, EKA expects one, ops-agent has no Terraform), so the integration cannot be applied to AWS as-is; see `docs/deployment/AWS_SETUP_BILLING_DEPLOYMENT_GUIDE.md`. Kafka/MSK is not deployed.
- Centralizing embeddings in ai-gateway. The platform claims **governed chat-completion egress** only for migrated paths.

## 5. Actors and authority

| Actor | Allowed action |
|---|---|
| Analyst | Starts eligible investigations and searches own-tenant knowledge. |
| Approver | Approves or rejects a routed proposal; must differ from the maker. |
| SRE administrator | Manages own-tenant knowledge documents through `reconcile-ai`. |
| Gateway operator | Configures tenant budget policy. |
| reconcile-ai | Owns breaks, evidence, proposals, approvals, audit, and resolution. |
| EKA | Owns knowledge ingestion/retrieval; has no reconciliation business authority. |
| ai-gateway | Owns chat-completion governance and invocation ledger; has no business authority. |
| RERO, if retained | Produces a recommendation only; owns no write credential to `reconcile-ai`. |

## 6. Functional requirements

| ID | Requirement | Priority |
|---|---|---|
| FR-01 | All platform services validate a shared issuer, expected audience, expiry, and required claims. | Must |
| FR-02 | A user token is accepted only by `reconcile-ai` and is never used for downstream calls. | Must |
| FR-03 | `reconcile-ai` acquires service credentials by tenant and target. A token with the wrong audience is rejected. | Must |
| FR-04 | Tenant identifiers satisfy the platform pattern and originate only from a validated token. A caller-supplied `X-Tenant-Id` header is refused with 400 (E-60). | Must |
| FR-05 | The gateway console signs in with the OIDC authorization code flow and PKCE S256 through a public client with an exact redirect; plain PKCE, the password grant and client credentials are refused on that client; its roles (`SECURITY_AUDITOR`, `RISK_REVIEWER`, `GATEWAY_OPERATOR`) are separated on the gateway. **Built, local proof 25 of 25 (E-61); the console UI was not driven in a browser.** | Should |
| FR-10 | An administrator can upload, list, inspect, and delete own-tenant knowledge through `reconcile-ai`. | Must |
| FR-11 | Analysts can search own-tenant knowledge through `reconcile-ai`; retrieval is context, not break evidence. | Should |
| FR-12 | Knowledge queries are masked before leaving `reconcile-ai`; suspect hits are excluded before use. | Must |
| FR-13 | Every knowledge search reports one of `ok`, `empty`, `unavailable`, or `rejected`. | Must |
| FR-14 | An EKA outage does not become an `empty` result; the single default `KNOWLEDGE_FAIL_CLOSED=false` continues the investigation without knowledge and records `unavailable`. | Must |
| FR-15 | An EKA chunk identifier can never satisfy the break evidence citation verifier. | Must |
| FR-20 | One existing `reconcile-ai` chat-completion path can use ai-gateway when enabled. | Must |
| FR-21 | Gateway calls use the actual synchronous contract: final success is `200`; an in-progress duplicate is `409`; there is no gateway polling API. | Must |
| FR-22 | `504 UNKNOWN_OUTCOME` and `409 IDEMPOTENCY_UNKNOWN_OUTCOME` are never retried or failed over; they end the job, and a later retry is a new job. Other caller retries are at most 1, same key, within the job deadline. | Must |
| FR-23 | Every gateway terminal path has a reconciled record linking `jobId` and `invocationId`. Budget, risk and sensitivity blocks each have exactly one ledger row; only auth/schema rejections have none. | Must |
| FR-24 | Masked sensitive input can progress under policy; detected unmasked card, IBAN, or national-ID input with a real-provider policy is blocked and routed to manual review. | Must |
| FR-25 | Budget exhaustion produces a typed failure and no proposal. | Must |
| FR-26 | **Built (D1.3.1, E-48; CI green):** ai-gateway forwards tool definitions and returns the model's tool calls on `/chat`; it never executes a tool. The caller keeps its own read-only, RBAC-checked, audited tools. Contract: `contracts/gateway/tool-calling.v1.md`. | Must for D1.3.1 |
| FR-27 | **Built (D1.3.1, E-48, E-50):** each agent step is a governed call: per-client tool allow-list, injection guard and masking on tool results, no semantic cache, per-run step and token limits, and a ledger row with tool names and counts only (never arguments or results). | Must for D1.3.1 |
| FR-28 | **Built (D1.3.1, E-49, E-51):** ops-agent uses the gateway by default; a direct provider mode exists for local development only, and the provider key lives only on the gateway. One live `gpt-4o-mini` run through the gateway cost USD 0.000392. | Must for D1.3.1 |
| FR-29 | The ops-agent alert webhook accepts only an OAuth2 client-credentials token with audience `ops-agent` and role `OPS_ALERT_SENDER`; no token, a garbage token and a wrong-audience token give 401, a wrong role gives 403; the legacy shared webhook token is off in gateway mode. Alertmanager's `http_config.oauth2` is the supported sender. Against the real gateway a 403 `TOOL_NOT_ALLOWED` ends a run `FAILED/GATEWAY_TOOL_NOT_ALLOWED` and a 429 `AGENT_RUN_LIMIT` ends it `STOPPED/GATEWAY_RUN_LIMIT`, each with an email. **Built, local proof 13 of 13 (E-59) and E-53; CI run id pending push.** | Must |
| FR-30 | **Conditional:** RERO start is idempotent per tenant and canonical business-input fingerprint. | Must if Q3 starts |
| FR-31 | **Conditional:** RERO reads only job-scoped data through read-only tools and server-side job-state invalidation rejects a terminal/cancelled job. | Must if Q3 starts |
| FR-32 | **Conditional:** RERO self-check may add manual review only; confidence is informational. | Must if Q3 starts |
| FR-33 | **Conditional:** reconcile-ai validates RERO citations against server-recorded served evidence before policy gating. | Must if Q3 starts |

## 7. Non-functional requirements

| ID | Requirement |
|---|---|
| NFR-01 | Cross-tenant access returns 404 and every new boundary has a release-blocking negative test. |
| NFR-02 | No break text, evidence text, prompts, model outputs, access tokens, or raw sensitive matches appear in logs, metrics, traces, or run traces. |
| NFR-03 | Outbound calls use explicit connect/read timeouts; safe failures are typed; unknown outcome is never retried. |
| NFR-04 | Feature flags default to disabled; existing suites remain green with integration flags off. |
| NFR-05 | Metrics use bounded labels and no tenant label. W3C trace context is propagated. |
| NFR-06 | CI uses fakes/stubs and synthetic data; a live provider run is opt-in and excluded from CI. |
| NFR-07 | All measurable claims name the configuration, date, commit, command, and evidence artifact. |
| NFR-20 | Under N = 10 to 25 concurrent investigations no request crashes the service or leaves a job stuck, each 429 source (reconcile-ai start limiter, EKA per-user limiter, gateway tenant limits) has a typed, visible outcome, no break is resolved without approval, and logs hold no payload or secret. **Built, local proof (E-63, one laptop, stub latency, at most 25 parallel, one replica each): behaviour figures, not capacity.** |
| NFR-21 | Every repository states, in `AI_USE_POLICY.md`, its README and (for source files) a copyright header with a unique canary marker, that all rights are reserved, that the code is view-only and that AI training, AI-based analysis or reproduction, dataset inclusion and scraping are not permitted without written permission; the showcase site's robots.txt blocks named AI crawlers. These are legal notices and detection aids, not technical controls. **Done as documents (2026-11-19). A view-only proprietary `LICENSE` is committed in ai-gateway and reconcile-ai and present but uncommitted in platform, EKA, ops-agent and rero.** |

## 8. Acceptance criteria

| ID | Criterion |
|---|---|
| AC-01 | Audience/issuer tests accept each intended token and reject tokens intended for another service. |
| AC-02 | Tenant A document upload followed by Tenant B exact-text search returns no result. |
| AC-03 | With EKA unavailable, a supported investigation continues without knowledge and records `unavailable`; it does not report `empty`. |
| AC-04 | Knowledge IDs offered as break citations are deterministically rejected. |
| AC-05 | A migrated gateway path maps real gateway `200`, `409`, budget, risk/sensitivity, and unavailable outcomes. |
| AC-06 | A controlled post-send timeout creates exactly one provider request and yields `UNKNOWN_OUTCOME` without retry. |
| AC-07 | Gateway terminal paths reconcile `jobId → invocationId`; `GatewayLedgerIT` asserts one ledger row for each budget, risk and sensitivity block. |
| AC-08 | Masked and unmasked sensitive-input scenarios are demonstrated with synthetic data and documented policy outcomes. |
| AC-09 | **Conditional:** RERO cannot change reconciliation state, a `CHALLENGE` reaches manual review, and terminal jobs reject its run token. |
| AC-10 | Compose golden path and demo script pass for the enabled phase; every public claim links to the evidence register. |
| AC-11 | **Met (D1.3.1, E-50, E-53):** with the stub provider, a scripted ops-agent run completes only through the gateway; each step has a ledger row with `agent_run_id`; the 13th step in a run and a run over 40 000 tokens get `429 AGENT_RUN_LIMIT`; a tool not on the client's allow-list gets `403`; a model with no tool support gets `422`. |
| AC-12 | **Met (D1.3.1, E-48):** a prompt-injection string inside a tool result is blocked or masked before it reaches the model; ledger, logs, metrics and traces hold no tool arguments or results (`PayloadLeakageIT`). |
| AC-13 | **Met in part (D1.3.1, E-49):** ops-agent in gateway mode holds no provider key; a build test fails if a direct provider URL is configured in gateway mode; a NetworkPolicy example blocks its direct egress. The NetworkPolicy example is a template; its real-cluster apply is tracked separately and is not claimed here. |
| AC-14 | FR-29. Real Alertmanager containers: the sender gets 202 and the alert becomes a tenant-a run invisible to tenant-b; the viewer-role Alertmanager gets 403 and delivers 0; the wrong-secret Alertmanager is refused by Keycloak and delivers 0. Met locally, 13 of 13 (E-59). |
| AC-15 | FR-01, FR-02, FR-04. Every platform-realm token shape is accepted at its own service and refused at the others (wrong audience 401, wrong role 403); gateway ledger rows carry the token's tenant; cross-tenant read 404; `X-Tenant-Id` 400; the gateway tool allow-list is per client; EKA maps tenant-a and tenant-b to different owners. Met locally, 27 of 27 (E-60). reconcile-ai is tested as a token consumer only. |
| AC-16 | FR-05. Scripted authorization code with PKCE S256 works for the three console roles; the gateway role matrix holds; no challenge, `plain`, an unregistered redirect, a wrong verifier, code replay and the password and client-credentials grants are refused; CORS allows only `http://localhost:5173`. Met locally, 25 of 25 (E-61). |
| AC-17 | NFR-20. At N = 25 the default configuration accepts 20 and answers 5 with 429 `Retry-After: 3`; with a wide pool 25 of 25 succeed, an EKA 429 becomes `UNAVAILABLE / RATE_LIMITED` and continues, a gateway 429 is retried once under the same key; fail-closed jobs fail retryably with no model call; with EKA paused lookups time out and then the breaker opens; no break is `RESOLVED`; log scan 0 hits. Met locally (E-63). |
| AC-18 | FR-29. A tool off the allow-list and a 13th step against the real gateway end the ops-agent run cleanly with a typed reason and an email, with no leak. Met locally (E-53). |
| AC-19 | NFR-21. `AI_USE_POLICY.md` and a canary marker exist in all six repos; the policy forbids training, AI analysis, dataset inclusion and scraping. Met as documents (file check 2026-11-19). |

## 9. Risks and limits

| Risk | Decision / mitigation |
|---|---|
| Per-tenant service clients do not scale. | Limit v1 to a few demo tenants; document token exchange or tenant-aware EKA mapping as future work. |
| RERO duplicates built agent modes. | Keep it conditional; publish the comparison whether it is kept or cut. |
| A RERO token needs two audiences. | If Q3 ships, document it as a short-lived exception, not strict audience separation; use fixed model policy, budget, and egress limits. |
| Pattern masking misses free-form confidential data. | State this limit; use synthetic data; a detected sensitive value blocks real-provider use. |
| The gateway does not govern embeddings. | Use exact wording: governed chat-completion egress for migrated paths. |
| Existing documentation claims drift from code. | Evidence register and Q0 code/CI reconciliation are blocking. |
| Gateway budget/sensitivity not actually usable. | Q0.7 inventory decides: shrink Q2 to Q2.1–Q2.4 on the stub provider, or make the gateway work a prerequisite. |
| "Exactly-once" overclaim. | Banned wording (also banned in ai-gateway). Use "exactly one provider request". |
| The integration is assumed to be one-command deployable to AWS. | It is not: Terraform roots are independent and ops-agent has none. The AWS guide lists three network options; a shared-VPC root is to be confirmed and tested on LocalStack first. |
| Identity proofs run only locally (Docker plus three sibling repos), not in CI. | Recorded as local pass with the CI run id pending; a CI job for the `int` stack is a follow-up. |
| A view-only licence and policy cannot stop copying. | Stated as a legal notice and detection aid (canary); no technical enforcement is claimed. |

## 10. Portfolio claim boundary

After Q2, the defensible claim is:

> Implemented a Java system of record with tenant-isolated retrieval and a governed chat-completion gateway; deterministic Java validation and human approval retain decision authority, while unknown model outcomes are handled without unsafe retry.

Do not claim RERO, centralized embeddings, production availability, cost savings, or performance improvements until their evidence rows are complete.
