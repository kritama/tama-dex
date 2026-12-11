# Design

## Context

`Tama.Dex.execute/5` checks the caller's scopes, the confirmation field and the input schema, then calls the executor registered for the operation's source exactly once. Results are `{:ok, result}`, the executor's own valid error, or a `Tama.Dex.Error` whose `dispatched` says whether the executor was called. Inputs and results are never stored, logged or emitted.

## Goals

- One `execute` call for up to 32 operations.
- Identical per-step checks to single calls, all done before any dispatch.
- Executors that can run a batch remotely in one request get it whole.
- No replay of a possibly accepted operation.

## Non-Goals

- Transactions or rollback.
- Passing results between steps.
- Parallel dispatch.
- A new profile version.

## Decisions

### 1. Input

```json
{
  "steps": [
    {"cassette": "…", "operation_id": "instance.exec", "input": {"instance": "web", "command": ["git", "pull"]}},
    {"cassette": "…", "operation_id": "instance.exec", "input": {"instance": "web", "command": ["mix", "test"]}}
  ],
  "on_error": "stop"
}
```

`@execute_input` becomes `oneOf` the current object and the batch object. Both keep `additionalProperties: false`.

### 2. Validate everything first

`Tama.Dex.execute_batch(index, steps, on_error, opts)` resolves and validates every step as `execute/5` does. The first refusal returns `{:error, %Tama.Dex.Error{kind: :batch_refused, dispatched: false, details: %{"step" => index, "kind" => kind}}}`. More than 32 steps is `:batch_too_large`; steps resolving to more than one source is `:mixed_sources`. Only then is anything dispatched.

### 3. Executor callback and fallback

```elixir
@callback execute_batch(calls :: [{Call.t(), map()}], on_error :: :stop | :continue) ::
            [{:ok, map()} | {:error, map()} | :not_run | :unknown]
@optional_callbacks execute_batch: 2
```

The executor returns one entry per step, in order. tama-dex validates each `{:ok, result}` and `{:error, error}` against the operation's schemas as for single calls. A list of the wrong length, or a raise or exit, marks every step without an entry `unknown` and reports the batch with `dispatched: true`.

Without `execute_batch/2`, tama-dex calls `execute/2` per step in order. A step whose executor raises or exits is `unknown`, and later steps are `not_run`. With `on_error: :stop`, steps after a `failed` step are `not_run`.

### 4. Step outcomes

| Status | Meaning |
|---|---|
| `ok` | Valid result |
| `failed` | The operation's own valid error |
| `unknown` | Dispatched, outcome lost or invalid. May have taken effect |
| `not_run` | Never dispatched |

An `unknown` step makes every later step `not_run`, whatever `on_error` says. tama-dex never retries.

### 5. MCP output

The batch output is `{"steps": [{"cassette", "operation_id", "source", "status", "result" | "operation_error" | "error"}], "dispatched": boolean}`. `dispatched` is true when any step was dispatched. The single-call output is unchanged.

### 6. Telemetry

`[:tama_dex, :execute_batch]` carries the source, step count and the count of each status. No inputs, results, errors or operation documents.

## Risks

- **Executor contract mistakes.** A batch executor that returns too few entries could hide effects. Missing entries are `unknown`, never `not_run`.

## Migration

Hosts upgrade without code changes; batches use the fallback until an executor implements `execute_batch/2`.

## Open Questions

- Whether a later version allows parallel dispatch for read-only operations.
