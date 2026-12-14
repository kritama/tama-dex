# Spec Delta

## ADDED Requirements

### Requirement: TamaDEX namespace in 0.3.0

The library SHALL move all public Elixir modules from `Tama.Dex` to `TamaDEX` without compatibility modules. It SHALL preserve the Hex and OTP name `:tama_dex`, configuration, existing telemetry, command discovery, cassette and SQLite formats, both operation profiles, search and single-call semantics.

#### Scenario: Existing host upgrades

- **WHEN** a host adopts 0.3.0 and recompiles its adapters under the new namespace
- **THEN** it can start `TamaDEX.Index`, load an existing cassette and execute a dotted ID through `TamaDEX.MCP` and `TamaDEX.Executor`
- **AND** `mix tama.dex.cassette` still invokes `Mix.Tasks.Tama.Dex.Cassette`.

### Requirement: Batch input

The `execute` tool SHALL accept exactly one closed form, the original single call or a batch requiring a nonempty `steps` array of single calls with optional `on_error` of `stop` (default) or `continue`. Each call SHALL require exactly `cassette`, `operation_id` and object `input`. The MCP schema SHALL let well-formed oversize requests reach the handler. The handler and library SHALL enforce 1–32 calls before lookup.

#### Scenario: Single call unchanged

- **WHEN** the request is a single call without `steps`
- **THEN** the original single-call result and error contracts apply.

#### Scenario: Oversize batch

- **WHEN** the host validates and handles 33 well-formed steps
- **THEN** the result is `batch_too_large` with `dispatched: false` and no executor call.

#### Scenario: Malformed request

- **WHEN** the array is empty, a step contains another batch or both input forms are present
- **THEN** return `invalid_arguments` without dispatch.

### Requirement: Validation before dispatch

`TamaDEX.execute_batch/4` SHALL preflight every step before dispatch using the same visibility, scopes, confirmation, registration and schema rules as `execute/5`. The first step refusal SHALL return `batch_refused` with one-based step and safe kind. Different verified routing sources SHALL produce `mixed_sources`. A source or operation ineligible for batching SHALL produce `not_batchable`. All refusals SHALL have `dispatched: false`.

#### Scenario: Missing scope

- **WHEN** step 2 of 3 lacks authorization
- **THEN** report step 2 using the single-call visibility rules and invoke no executor.

#### Scenario: Same host with different routing sources

- **WHEN** steps resolve to `exos` and `exos_skills`
- **THEN** fail with `mixed_sources` before forwarding and never split the request.

#### Scenario: Multiple cassettes on one source

- **WHEN** two authorized skill cassettes resolve to `exos_skills` and a compatible target and provider
- **THEN** their different cassette names alone do not prevent batching.

### Requirement: Batch callback and response identity

Dex SHALL invoke an available `TamaDEX.Executor.execute_batch/2` exactly once with ordered validated call/input pairs and mode. It SHALL accept only the tagged approval, refusal, pending and outcomes forms defined in the design. `TamaDEX.MCP.handle_execute/4` SHALL validate and emit mutually exclusive response shapes, preserving verified execution identity when available. It SHALL NOT replay, split or fall back after submission.

#### Scenario: Approval precedes all dispatch

- **WHEN** the adapter returns a verified approval pause
- **THEN** return `approval_required` containing `execution_id`, `plan_id`, `plan_digest` and `step_id` with `dispatched: false` and no outcomes.

#### Scenario: Accepted work exceeds the wait

- **WHEN** the remote adapter reports pending work with an execution ID
- **THEN** return `pending` with that ID and `dispatched: true` for host status recovery.

#### Scenario: Admission refused remotely

- **WHEN** the host verifies a definitive pre-dispatch refusal
- **THEN** return its bounded `error` with `dispatched: false` and no invented receipts.

### Requirement: Indexed outcomes without replay

The output SHALL contain an ordered entry per requested step with original cassette, operation ID and source. `ok` SHALL carry a validated `result`, `failed` a validated `operation_error`, `unknown` a bounded `error` and `not_run` no payload. Report `dispatched: true` if any step ran or may have run. Dex SHALL preserve independently verified receipts by one-based index. Missing, duplicated, invalid or ambiguous results SHALL be `unknown`. Only proof of non-dispatch SHALL permit `not_run`.

#### Scenario: Recovery from invalid output

- **WHEN** an unambiguous step result fails validation and has safe declared identity values
- **THEN** report `unknown` with an `invalid_output` error carrying only those bounded values in `details.identity`
- **AND** a local executor stops even under `continue`, without exposing those values in diagnostics.

#### Scenario: Contradictory refusal

- **WHEN** a refusal names a post-dispatch error such as `dispatch_failed` or `invalid_output` as its cause
- **THEN** report all steps as `unknown` and never retry.

#### Scenario: Short reply

- **WHEN** only receipts 1–3 are available for five submitted steps
- **THEN** preserve those receipts and mark both 4 and 5 `unknown`.

#### Scenario: Lost reply

- **WHEN** the entire callback reply is lost or invalid after submission
- **THEN** mark all steps `unknown` with batch `dispatched: true` and never retry.

#### Scenario: Ambiguous index

- **WHEN** a three-step reply contains two receipts for 1 and one each for 3 and 4
- **THEN** report 1 and 2 as `unknown`, validate 3 independently and ignore 4.
- **AND** a malformed receipt tuple that names an index still makes a second receipt for that index ambiguous.

### Requirement: Sequential fallback

Sequential execution SHALL require a trusted `batch_fallback: :local` registration, absence of `execute_batch/2` and a side-effect-free `validate_batch/2` callback. After ordinary preflight, Dex SHALL call this validator once with all checked call/input pairs in order and the error mode. The validator SHALL check operation eligibility, target and provider compatibility using host policy. Only `:ok` SHALL allow `execute/2` on those same pairs. A refusal SHALL prevent all dispatch in both modes.

After successful local validation Dex SHALL stop on a validated operation failure under `stop` and proceed under `continue`. An invalid response, exception, exit or throw during execution SHALL halt dispatch in either mode.

#### Scenario: Late ineligible operation

- **WHEN** local steps 1 and 2 are eligible but step 3 is interactive and the validator returns `{:error, 3, :not_batchable}`
- **THEN** both `stop` and `continue` return `not_batchable` with `details.step` equal to 3 and `dispatched: false`
- **AND** no `execute/2` call occurs.

#### Scenario: Local eligibility cannot be established

- **WHEN** a local fallback registration lacks the validator or the validator raises, throws, exits or returns malformed data
- **THEN** Dex SHALL return `not_batchable` with `dispatched: false` without running any step.

#### Scenario: Uncertain local outcome

- **WHEN** local step 2 returns an invalid result under `continue`
- **THEN** step 2 is `unknown` and the untouched suffix is `not_run`.

#### Scenario: Unsupported remote executor

- **WHEN** a remote executor lacks the batch callback
- **THEN** refuse with `not_batchable` without invoking `execute/2`.

### Requirement: Bounded batch telemetry

Dex SHALL emit a `[:tama_dex, :execute_batch]` span with only the verified source when known, bounded step count and counts by status. It SHALL NOT store, log or emit inputs, results, errors, approval or execution identifiers in diagnostics.

#### Scenario: Telemetry content

- **WHEN** a batch completes with mixed outcomes
- **THEN** metadata contains only the source and counts.
