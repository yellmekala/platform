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

## Status

Q0 is in progress. The integration flags (`KNOWLEDGE_ENABLED`, `GATEWAY_ENABLED`) default to `false`, and `KNOWLEDGE_FAIL_CLOSED` defaults to `false`.
