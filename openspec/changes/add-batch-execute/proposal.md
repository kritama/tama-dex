# Proposal

## Why

Hosts expose only `search` and `execute`, so an agent that needs several operations calls `execute` once per operation. Each call costs the agent a model turn, and for remote sources a network round trip, while the operations themselves are often quick. Hosts such as Macus, and the ExOS gateways behind it, can run a batch in one request if tama-dex hands it to them whole.

## What Changes

- The `execute` tool's input accepts either the current single call or a batch: `steps`, 1 to 32 calls of `{cassette, operation_id, input}`, and `on_error` of `stop` (default) or `continue`.
- `Tama.Dex.execute_batch/4` checks scopes, confirmation fields and input schemas of every step before dispatching any. A refusal of any step refuses the batch with nothing dispatched. Steps from more than one source are refused with `mixed_sources`.
- `Tama.Dex.Executor` gains an optional `execute_batch/2` callback, called once with every validated step. When an executor does not export it, tama-dex calls `execute/2` for each step in order, honouring `on_error`.
- The output reports each step as `ok`, `failed`, `not_run` or `unknown`, with its result or error. Nothing is retried.
- `Tama.Dex.MCP.handle_execute/4` accepts both forms.
- The `tama-operations/1` profile does not change. Operation documents are untouched; the tool shape belongs to tama-dex.

## Capabilities

### New Capabilities

- `batch-execute`: the batch input and output of `execute`, validation before dispatch, the executor callback and fallback, and step outcomes.

### Modified Capabilities

None. The single-call form of `execute` is unchanged.

## Impact

- **Hosts:** Macus (`add-batch-execute`, upmaru/macus#87) and the ExOS agent gateway (upmaru/exos#13) accept batches. Hosts that don't register a batch-capable executor still get ordered batches through the fallback.
- **Executors:** unchanged unless they opt in to `execute_batch/2`.
- **Telemetry:** a new `[:tama_dex, :execute_batch]` span with bounded metadata.
