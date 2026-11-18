# Contracts

JSON Schemas shared by provider and consumer tests (TDD §3). Each schema has an explicit `$id` and a version in its file name.

| Contract | Folder | Stage | Status |
|---|---|---|---|
| A: reconcile-ai → EKA search and documents | `eka/` | Q1.2 | not started |
| B: reconcile-ai → ai-gateway chat | `gateway/` | Q2.1 | schemas v1 copied from gateway `4c6b5c8` (validated there by `ConsumerContractIT`, CI green); reconcile-ai consumer test not started |
| C: reconcile-ai ↔ RERO, conditional | `rero/` | Q3.1 | schemas v1 (7) and examples written; RERO provider tests (Q3.1 to Q3.6, fakes only) validate them in the `rero` service; reconcile-ai consumer test not started |

Rules: schemas describe the **actual** provider behavior from its `PLATFORM_FACTS.md`, not the desired behavior. A change here needs the provider test and the consumer test to pass in the same increment.
