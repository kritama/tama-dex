# Design

## Context

The host supervises the index, supplies the verified caller and registers an executor for each source. Dex validates data and calls that adapter. It opens no network connection and owns no approval, policy or execution state. A batch provides ordered execution without transactions, rollback, parallelism or references between steps.

## Decisions

### 1. One breaking upgrade

Move the whole module tree from `Tama.Dex` to `TamaDEX` in a dedicated implementation commit before adding the batch API. Expose no legacy modules. For example, change `alias Tama.Dex` to `alias TamaDEX, as: Dex` if keeping short references. Update fully qualified references, behaviour declarations, named `@impl`, child specs, struct matches and types. Recompile consumers, including wrappers embedding tool definitions at compile time.

Keep the package, application and configuration keys, existing telemetry names and `:tama_dex_import`. Retain `Mix.Tasks.Tama.Dex.Cassette` for command discovery. Its implementation uses `TamaDEX.Cassette`. Existing cassettes, SQLite schema version and `tama-operations/1` and `tama-operations/2` profiles require no conversion. Preserve search and single-call behaviour including literal dotted IDs.

### 2. Input and admission

```json
{
  "steps": [
    {"cassette": "demo", "operation_id": "fixture.read", "input": {"profile": "alpha"}},
    {"cassette": "demo", "operation_id": "fixture.read", "input": {"profile": "beta"}}
  ],
  "on_error": "stop"
}
```

Use a root object with `oneOf` and two closed branches. Reuse the exact single-call schema for each step. Require a nonempty array and accept only optional `on_error` with `stop` (default) or `continue`. Reject hybrid, empty, nested and malformed forms as `invalid_arguments`. Advertise the 32-step limit in the description. Omit `maxItems: 32` at the MCP boundary so host schema validation passes a well-formed 33-step request to the handler. Check the limit there and in the library before lookup. Keep host request byte limits.

`TamaDEX.execute_batch(index, steps, on_error, opts)` takes ordered string-keyed step maps, an atom mode and the same trusted options as `execute/5`. Check the visible operation, verified scopes, confirmation, schema and registration for each call, preserving caller context, options and scope order. Report the first failure with one-based index and the same safe kind a single call would reveal. Never disclose a hidden operation. Reject ineligible operations before dispatch.

Resolve each cassette and operation from the authorized catalogue. Compare the verified Dex routing source, independently of the host, cassette name and skill metadata. Mixing `exos` and `exos_skills` returns `mixed_sources` before forwarding, even on one host. Different `skills_<source>` cassettes can share `exos_skills`. Preserve aliases and require one target and one compatible provider binding. Never split a batch to bypass admission. A single `agents.provision` with tools and skills remains one governed operation.

The host enforces target and provider checks and excludes interactive and owner-only operations. Skill pins are host data. Coordinate any optional `skill` search metadata with the shared output schema before enabling skill discovery under ExOS #23 and Macus #93. Ordinary batches require neither skills nor an expanded search schema.

### 3. Executor interface

```elixir
@type entry :: {pos_integer(), {:ok, map()} | {:error, map()} | :unknown | :not_run}
@callback execute_batch([{TamaDEX.Call.t(), map()}], :stop | :continue) ::
  {:approval_required, map()}
  | {:refused, TamaDEX.Error.t()}
  | {:pending, String.t()}
  | {:outcomes, String.t() | nil, [entry()]}
@callback validate_batch([{TamaDEX.Call.t(), map()}], :stop | :continue) ::
  :ok | {:error, pos_integer(), :not_batchable | :incompatible_target | :incompatible_provider}
@optional_callbacks execute_batch: 2, validate_batch: 2
```

Map a verified pause to `{:approval_required, approval}`, an explicit pre-dispatch refusal to `{:refused, reason}`, an accepted execution still running to `{:pending, execution_id}` and terminal receipts to `{:outcomes, execution_id, entries}` as shown above. Here `entries` pairs each one-based request index with its outcome. Check identity and uniqueness before exposing a result. Preserve successful receipts even when others are missing. Never label a missing result as a confirmed failure.

Use the same tags for the library return, normalizing outcomes into request order. A refusal carries a bounded error with `dispatched: false`. Approval carries exactly the four string keys shown below. Require bounded nonempty identifiers and a verified digest. A synchronous local executor can omit execution identity via `nil`. The remote adapter maps stable step IDs to indices and checks execution identity before returning results. It owns signing, version selection, idempotency and status lookup. Dex never creates remote IDs.

If the executor exports `execute_batch/2`, invoke it once. That adapter checks whole-batch eligibility before dispatch. Skip the local validator even if both callbacks exist. A remote host must check support before submission. Never decompose a remote batch.

#### Local eligibility before sequential execution

Without `execute_batch/2`, require both a trusted host registration of `batch_fallback: :local` and an exported `validate_batch/2`. Neither the caller nor a cassette may opt in. After all ordinary Dex checks pass, call the registered validator once with the complete ordered list of checked call/input pairs and the mode. Use trusted host policy and caller context to check every operation and input, excluding interactive and owner-only calls and enforcing a common target and compatible provider. The validator must have no side effects and must never dispatch.

Only `:ok` permits sequential `execute/2` calls on those same pairs in order. For `{:error, step, kind}`, report the first offending one-based index in `details.step`. Preserve `not_batchable` for an ineligible operation. Map target or provider mismatch to `batch_refused` with the safe reason in `details.kind`. Missing opt-in or validator, invalid replies (including out-of-range indices), raises, throws and exits yield a bounded `not_batchable` without fabricated step details. All such refusals carry `dispatched: false` in either mode. Never expose exception data.

After admission validate every returned JSON result or operation error against the same contract as `execute/5`. A valid operation error stops the suffix under `stop` and permits the next call under `continue`.

### 4. MCP output and recovery

Use one-based indices and four mutually exclusive batch responses. On the MCP boundary:

- `{"approval_required":{"execution_id":"ex_42","plan_id":"plan_42","plan_digest":"sha256:…","step_id":"s1"},"dispatched":false}` pauses the entire batch. No step ran. Review the complete bound preview before deciding.
- `{"error":{"kind":"batch_refused","details":{"step":2,"kind":"not_permitted"},"message":"Step refused","dispatched":false}}` is a definitive admission refusal. Preserve `batch_too_large`, `mixed_sources` and `not_batchable` as distinct kinds. Never turn a transport failure into a refusal.
- `{"pending":{"execution_id":"ex_42"},"dispatched":true}` identifies accepted work whose effects cannot yet be excluded. Recover by status, never by starting another batch.
- `steps` and `dispatched` carry the ordered outcomes. Preserve `execution_id` when known. Each step identifies its cassette, operation ID and routing source. Use `ok` with a result, `failed` with a validated operation error, `unknown` with a bounded error, or `not_run` without a payload. Batch `dispatched` means at least one operation ran or may have run. Single-call error semantics stay unchanged.

Use closed schema branches and reuse the single error envelope. Include `result` only for `ok`, `operation_error` only for `failed` and a sanitized `error` only for `unknown`. Rebuild identity from the original calls. Return one step per input in order. Validate every receipt against its operation. Duplicate indices make the affected outcome ambiguous. Ignore foreign indices without shifting valid ones. Discard unsupported claims of non-dispatch. Invalid control replies, exceptions, exits and throws after submission never establish refusal.

When an unambiguous result or operation error fails validation, keep the same bounded `x-tama-identity` fields as a single call. If any survive, the library returns `{:unknown, %TamaDEX.Error{kind: :invalid_output}}` for that step. MCP exposes only the sanitized error with `details.identity`. Otherwise keep bare `:unknown`. This enrichment is produced by Dex alone. The adapter entry contract is unchanged.

Only the component controlling dispatch can stop the sequence. In local fallback a lost or invalid outcome stops further calls even under `continue`. ExOS also stops at an uncertain provider step and records the untouched suffix. A remote observer preserves independently validated receipts and marks every missing, invalid or ambiguous entry `unknown`. Only explicit proof of non-dispatch permits `not_run`. A short five-step reply containing receipts 1–3 leaves **both** 4 and 5 unknown. A lost whole reply leaves every step unknown. Never replay or fall back after remote submission.

Only an authenticated owner decision on the original execution can release a paused plan. The gateway submits one signed `POST /executions` with a stable dispatch ID, unique step IDs, exact contract versions, inputs and explicit error mode. It relays decisions to `POST /executions/{id}/approvals` and recovers status via signed `GET /executions/{id}`. Neither status lookup nor a missing payload permits replay.

### 5. Telemetry

The `[:tama_dex, :execute_batch]` span includes only a verified source when known, bounded step count and counts per status. No execution or approval IDs, documents, inputs, outputs, errors or exception data in storage, logs or telemetry.

## Migration and risks

The Opsmaru Incus development/test requirement `~> 0.1` permits 0.3.0. Before publication constrain its old adapters to a tested compatible range below 0.3.0 and verify a clean resolution. Existing Macus `~> 0.1.0` and ExOS `~> 0.2.0` requirements already exclude the breaking release. After an authorized 0.3.0 release, migrate each consumer's modules, lockfile and requirement to `~> 0.3.0` together. Keep older consumers pinned until migrated. Qualify remote support before enabling batching.
