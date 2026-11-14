# Evidence Register

| Field | Value |
|---|---|
| Version | 1.1 (2026-11-14) |
| Purpose | Every **[Built]** claim used in a README, deck or interview needs a row here. A claim with no row is not used. |
| Rule | Status is **CI green** (a CI run link exists), **local pass** (run on a machine, no CI link) or **doc only** (stated in a document, not verified). Never carry a test count across documents without its row. |
| Facts files (Q0.1) | Committed 2026-11-14. reconcile-ai `82eecd3` (facts taken from `9ee707d`); EKA `a9fe2cf` (from `1e81215`); ai-gateway `2670535` (facts committed in the same commit they describe; earlier draft row cited `8bf83df`). Rows below stay **doc only** until a run is recorded. |

## How to fill a row
1. Run the command in a clean checkout. 2. Paste the commit SHA and the output line. 3. Link the CI run if there is one. 4. Change the status.

## Register

| ID | Claim | Repo | Commit SHA | Test or command | Date | Artifact link | Status |
|---|---|---|---|---|---|---|---|
| E-01 | reconcile-ai Java baseline builds and passes its suite (counts 96 / 140 / 15 from CI #29) | reconcile-ai | `9ee707d` (facts in `82eecd3`) | `mvn verify` | | | doc only |
| E-02 | reconcile-ai validates OIDC issuer and audience in OIDC mode | reconcile-ai | | `SharedIssuerIT` (planned) | | | doc only |
| E-03 | Only `ResolutionCommitService` resolves a break | reconcile-ai | | ArchUnit rule | | | doc only |
| E-04 | `reviewerChallenged` routes a proposal to `MANUAL_REVIEW` | reconcile-ai | | gate unit test | | | doc only |
| E-05 | EKA edge: tenant isolation per owner via `iss + sub` | EKA | `1e81215` (facts in `a9fe2cf`) | edge tests (47) | | | doc only |
| E-06 | EKA agent and UI test counts (80, 39) | EKA | | `pytest`, UI tests | | | doc only |
| E-07 | ai-gateway: `200`/`409` idempotency, no `202` | ai-gateway | `2670535` (facts in `2670535`) | idempotency IT | | | doc only |
| E-08 | ai-gateway: post-send timeout → `UNKNOWN_OUTCOME`, never retried | ai-gateway | | executor IT | | | doc only |
| E-09 | ai-gateway: one ledger row per terminal path reaching invocation processing | ai-gateway | | `LedgerCompletenessTest` | | | doc only |
| E-10 | 28-case evaluation exists; agent mode cost about 8x single-call | reconcile-ai | | eval report | | | doc only |

## Spike results (Q0)

| ID | Spike | Result | Evidence (decoded claims, secrets removed) | Date |
|---|---|---|---|---|
| S-1 | One realm, per-tenant client, scoped audiences; each service accepts only its audience | not run | | |
| S-2 | Service identity reaches EKA edge and keeps owner isolation | not run | | |
| S-3 | Gateway receives the service token and records usage against its tenant | not run | | |

Go for Q1 only when S-1, S-2 and S-3 are recorded as pass.
