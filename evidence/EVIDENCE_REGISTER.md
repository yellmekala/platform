# Evidence Register

| Field | Value |
|---|---|
| Version | 1.9 (2026-11-15) |
| Purpose | Every **[Built]** claim used in a README, deck or interview needs a row here. A claim with no row is not used. |
| Rule | Status is **CI green** (a CI run link exists), **local pass** (run on a machine, no CI link) or **doc only** (stated in a document, not verified). Never carry a test count across documents without its row. |
| Facts files (Q0.1) | Committed 2026-11-14. reconcile-ai `82eecd3` (facts taken from `9ee707d`); EKA `a9fe2cf` (from `1e81215`); ai-gateway `2670535` (facts committed in the same commit they describe; earlier draft row cited `8bf83df`). Rows below stay **doc only** until a run is recorded. |

## How to fill a row
1. Run the command in a clean checkout. 2. Paste the commit SHA and the output line. 3. Link the CI run if there is one. 4. Change the status.

## Register

| ID | Claim | Repo | Commit SHA | Test or command | Date | Artifact link | Status |
|---|---|---|---|---|---|---|---|
| E-01 | reconcile-ai Java baseline builds and passes its suite: 96 unit / 143 integration / 15 UI | reconcile-ai | `0393997` | CI workflow `ci` (`mvn clean verify`, `ng test`) | 2026-11-14 | `https://github.com/<owner>/reconcile-ai/actions/runs/43564404616` (run #33) | **CI green** |
| E-02 | reconcile-ai validates OIDC issuer and audience when `reconcile.security.issuer-uri` is set (`aud` must contain `reconcile-api`; foreign-realm and dev-key tokens get 401). Local demo-key mode checks neither | reconcile-ai | `a721fb3` | `KeycloakIT.foreignOrIncompleteTokensAreRejected` (real Keycloak container, run by `mvn verify`); decoder in `SecurityConfig.identityProviderDecoder`. The planned `SharedIssuerIT` is not needed for this claim and is not built | 2026-11-15 | reconcile-ai CI #33 to #36 (`mvn clean verify`) | **CI green** |
| E-03 | Only `ResolutionCommitService` calls `markResolved` / `markApproved`; the class is package-private; the investigation and agent packages never reference it | reconcile-ai | `a721fb3` | `ResolutionPathArchitectureTest` (4 tests). It scans source text; it is not an ArchUnit rule, so say "source-scan test" | 2026-11-15 | reconcile-ai CI #33 to #36 | **CI green** |
| E-04 | `reviewerChallenged` routes a proposal to `MANUAL_REVIEW` with reason `REVIEWER_CHALLENGE`, checked before every other rule | reconcile-ai | `a721fb3` | `PolicyGateServiceTest.reviewerChallengeAlwaysMeansManualReviewAndIsCheckedFirst`; end to end `SupervisedInvestigationIT` (routeReason `REVIEWER_CHALLENGE`) | 2026-11-15 | reconcile-ai CI #33 to #36 | **CI green** |
| E-05 | EKA edge maps `iss` + `sub` to a pseudonymous owner id; isolation is per owner, not per tenant | EKA | `1e81215` (facts `a9fe2cf`) | `EdgeContractTest` (`meReturnsAPseudonymNotTheProvidersSubject`, `thePseudonymIsStableAndDiffersPerPerson`); edge suite 47 run, 0 failed; spike S-2 shows owner A / owner B isolation | 2026-11-14 | EKA CI run 43393823859 (all 12 jobs success) | **CI green** |
| E-06 | EKA test counts: ops agent 80 run (7 skipped), UI unit 39 (Vitest, 4 files) | EKA | `1e81215` | Maven (ops agent), Vitest | 2026-11-14 | EKA CI run 43393823859; `PLATFORM_FACTS.md` section 6 | **CI green** |
| E-07 | ai-gateway: `200`/`409` idempotency, no `202` | ai-gateway | `8f5b627` | `ChatEndpointIT` 9, `IdempotencyRaceIT` 3 (inventory rows 1–6) | 2026-11-14 | `inventory/GATEWAY_CAPABILITY_INVENTORY.md` | **local pass** (CI green on the later commit `4d7966d`; `IDEMPOTENCY_IN_PROGRESS` code string untested) |
| E-08 | ai-gateway: post-send timeout → `UNKNOWN_OUTCOME`, never retried | ai-gateway | `8f5b627` | `UnknownOutcomeIT` 2 (row 7) | 2026-11-14 | `inventory/GATEWAY_CAPABILITY_INVENTORY.md` | **local pass** |
| E-09 | ai-gateway: one ledger row per terminal path reaching invocation processing; none for auth/schema rejections or `RATE_LIMITED`, `IDEMPOTENCY_IN_PROGRESS`, `IDEMPOTENCY_KEY_REUSED` | ai-gateway | `cdddbac` | `GatewayLedgerIT` 7, `LedgerCompletenessTest` | 2026-11-14 | `inventory/GATEWAY_TDD_5_3_CONFIRMATION.md` | **CI green** (`ci` #22, `image` #10 on `cdddbac`) |
| E-11 | ai-gateway: budget 429, governance 503, risk and sensitivity 422 built | ai-gateway | `8f5b627` | `ReservationSequenceIT`, `ProjectionFailureIT`, `SecurityAuditIT`, `RestrictedNeverReachesPublicModelIT` | 2026-11-14 | `inventory/GATEWAY_CAPABILITY_INVENTORY.md` | **local pass** (stub provider; Q2 keeps Q2.1–Q2.7) |
| E-12 | ai-gateway full build | ai-gateway | `8f5b627` | `./mvnw -B verify`: 795 run, 4 skipped, 0 failed | 2026-11-14 | | **CI green** on `4d7966d` (`ci` #21, `image` #9), `cdddbac` (`ci` #22, `image` #10) and `4c6b5c8` (`ci` #23, `image` #11), all on main, 2026-11-14/15, from the Actions page (screenshots; run URLs not recorded). Local `8f5b627`: 795 run, 0 failed. History: `OutboxTransactionalIT.ledgerAndOutboxCommitTogether` failed once on `2670535` (run 43444853256) and passed on re-run; `4d7966d` removed one racy assertion from that test; root cause UNVERIFIED and not investigated further |
| E-10 | 28 labelled cases: single call 96.4% root cause at $0.00015/case, agent mode 100% at $0.0012/case (about 8x). Later 40-case supervised run (2026-11-13): SUPERVISED 7.9x, SUPERVISED_PLANNED 12.3x, limit was 5x | reconcile-ai | `0393997` | `OpenAiInvestigationEvalIT`, `OpenAiAgentEvalIT`, `SupervisedEvalIT` with `gpt-4o-mini`, temperature 0 | 2026-11-09, 2026-11-13 | `docs/proof/phase4-openai-eval.md`, `docs/proof/phase4g-supervised-eval.md` | **local live run, not in CI**; synthetic author-written cases, not a benchmark |

## Spike results (Q0)

| ID | Spike | Result | Evidence (decoded claims, secrets removed) | Date |
|---|---|---|---|---|
| S-1 | One realm, per-tenant client, scoped audiences; each service accepts only its audience | **pass** | `spikes/S-1.md`: 4 token shapes × 2 tenants, 5×2 acceptance matrix all as expected; realm `keycloak/realm-platform.json`; EKA `a9fe2cf`, gateway `2670535` | 2026-11-14 |
| S-2 | Service identity reaches EKA edge and keeps owner isolation | **pass** | `spikes/S-2.md`: two owners `uf8857c5…` / `u3baee9d…`; B gets 0 hits, 404 on get/delete, empty list; no EKA code change | 2026-11-14 |
| S-3 | Gateway receives the service token and records usage against its tenant | **pass** | `spikes/S-3.md`: 200 + replay, ledger rows `tenant-a OK` / `IDEMPOTENT_REPLAY`, cross-tenant lookup 404, eka-api token 401, tenant header 400 | 2026-11-14 |

All three spikes recorded as pass on 2026-11-14 (local run, no CI). Q1 may start once the Q0 doc corrections (Q0.2–Q0.4) and the gateway capability inventory (Q0.7) are committed.

Gateway consumer contract: `ConsumerContractIT` (6 tests) validates real responses against the v1 schemas; gateway `4c6b5c8`, `ci` #23 and `image` #11 green. Copy in `contracts/gateway/`. Q0 gate closed 2026-11-15.
