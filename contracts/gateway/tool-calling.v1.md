# Gateway tool-calling contract v1 (D1.3.1)

Shared contract between ai-gateway (provider of `POST /api/v1/chat`) and ops-agent (consumer).
The gateway forwards tool definitions to the model and returns the model's tool calls. It never executes a tool.
The caller (ops-agent) executes its own read-only, RBAC-checked, audited tools and sends the results back as `TOOL` messages.

## Request: `POST /api/v1/chat`

Headers:

| Header | Rule |
|---|---|
| `Authorization: Bearer <jwt>` | Gateway's existing JWT rules (audience `ai-gateway`, `tenant_id` 1–64 chars). ops-agent uses a client-credentials client. |
| `Idempotency-Key` | Mandatory (existing rule). ops-agent sends `<runId>:<step>`. |
| `X-Agent-Run-Id` | Optional, `[A-Za-z0-9._:-]{8,128}`. Required when `tools` is present. Groups the steps of one agent run for limits and the ledger. |

Body (additions to the existing `ChatRequest`; `messages` input shape only, `prompt` + `tools` is a 400):

```json
{
  "taskClass": "AGENT_TOOL_STEP",
  "messages": [
    {"role": "SYSTEM", "content": "You are an SRE triage agent..."},
    {"role": "USER", "content": "Alert: HighErrorRate on payments-api"},
    {"role": "ASSISTANT", "content": null,
     "toolCalls": [{"id": "call_1", "name": "query_prometheus", "arguments": "{\"query\":\"rate(http_requests_total[5m])\"}"}]},
    {"role": "TOOL", "toolCallId": "call_1", "content": "{\"series\":[...]}"}
  ],
  "tools": [
    {"name": "query_prometheus", "description": "Run a read-only PromQL query", "parameters": {"type": "object", "properties": {"query": {"type": "string"}}, "required": ["query"]}}
  ],
  "settings": {"maxOutputTokens": 700, "temperature": 0.0}
}
```

Validation:

- `TaskClass.AGENT_TOOL_STEP` is new. `tools` is allowed only with this task class, and this task class requires `tools`.
- `tools`: 1–16 items. `name` matches `^[A-Za-z0-9_-]{1,64}$`, unique. `description` ≤ 1024 chars. `parameters` is a JSON Schema object (`"type": "object"`), serialized ≤ 8 KB.
- `role` adds `TOOL`. A `TOOL` message needs `toolCallId` and `content`. An `ASSISTANT` message may have `toolCalls` (1–16; `id` ≤ 64, `name` as above, `arguments` a JSON string ≤ 16 KB) and then `content` may be null. Every `TOOL.toolCallId` must answer a `toolCalls[].id` in an earlier `ASSISTANT` message.
- Tool names must be on the calling client's allow-list (gateway config, keyed by JWT client id / `azp`). Otherwise `403`.

## Response (additions to the existing `ChatResponse`)

```json
{
  "invocationId": "…", "correlationId": "…", "status": "OK",
  "output": "",
  "finishReason": "TOOL_CALLS",
  "toolCalls": [{"id": "call_2", "name": "search_logs", "arguments": "{\"service\":\"payments-api\"}"}],
  "usage": {"inputTokens": 812, "outputTokens": 41, "source": "PROVIDER_REPORTED"}
}
```

- `finishReason`: `STOP | LENGTH | CONTENT_FILTER | TOOL_CALLS | OTHER` (now always returned).
- `toolCalls` present only when `finishReason = TOOL_CALLS`. `output` may be empty then.

## Errors (RFC 7807 problem+json, existing style)

| Status | `code` | When |
|---|---|---|
| 400 | `INVALID_TOOLS` | schema/size/name rules above, `tools` with wrong task class, dangling `toolCallId` |
| 403 | `TOOL_NOT_ALLOWED` | a tool name is not on the client's allow-list |
| 429 | `AGENT_RUN_LIMIT` | per-run step limit (default 12) or per-run token budget (default 40 000) exceeded for `X-Agent-Run-Id` |
| 422 | `TOOLS_NOT_SUPPORTED` | routing found no tool-capable model for the request |

## Governance rules (gateway side)

- `TOOL` message content is untrusted input: injection guard and masking run on it like `USER` content.
- Semantic cache is bypassed for `AGENT_TOOL_STEP`. Idempotency replay still applies.
- Ledger stores tool names offered, tool names called and counts, plus `agent_run_id`. Never tool arguments or results.
- Logs, metrics and traces carry no tool arguments or results (PayloadLeakageIT covers them).
- Streaming (`/chat/stream`) does not accept `tools` in v1 (400).
