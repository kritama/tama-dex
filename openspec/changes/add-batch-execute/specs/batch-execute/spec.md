# Spec Delta

## ADDED Requirements

### Requirement: Batch input

The `execute` tool's input schema SHALL accept either the single-call form or a batch with `steps`, 1 to 32 objects of `cassette`, `operation_id` and `input`, and `on_error` of `stop` (default) or `continue`. A batch with more than 32 steps SHALL fail with `batch_too_large` and dispatch nothing.

#### Scenario: Single call unchanged

- **WHEN** a host passes the existing single-call arguments
- **THEN** `execute` behaves exactly as before.

#### Scenario: Oversize batch

- **WHEN** a batch has 33 steps
- **THEN** the result is a `batch_too_large` error with `dispatched` false.

### Requirement: Validation before dispatch

`Tama.Dex.execute_batch/4` SHALL check the caller's scopes, the confirmation field and the input schema of every step before dispatching any step. Any failure SHALL return `batch_refused` with the failing step's index and kind, with `dispatched` false. Steps whose operations belong to more than one source SHALL fail with `mixed_sources`.

#### Scenario: Missing scope in one step

- **WHEN** the caller lacks the scope for step 2 of 3
- **THEN** the result is `batch_refused` naming step 2
- **AND** no executor is called.

#### Scenario: Mixed sources

- **WHEN** steps name operations from two sources
- **THEN** the result is `mixed_sources` and no executor is called.

### Requirement: Batch executor callback

When the source's executor exports `execute_batch/2`, tama-dex SHALL call it exactly once with every validated call in order and the `on_error` mode, and SHALL validate each returned result or error against the operation's schemas. Steps for which the executor returns no entry, or for which it raises or exits, SHALL be `unknown`.

#### Scenario: Remote batch

- **WHEN** a host's ExOS executor implements `execute_batch/2`
- **THEN** it is called once for a five-step batch, and `execute/2` is not called.

#### Scenario: Short reply

- **WHEN** a batch executor returns three entries for five steps
- **THEN** steps 4 and 5 are `unknown`.

### Requirement: Sequential fallback

When the executor does not export `execute_batch/2`, tama-dex SHALL call `execute/2` for each step in order. With `on_error: stop`, steps after the first `failed` step SHALL be `not_run`. A step whose executor raises or exits SHALL be `unknown`, and every later step SHALL be `not_run`.

#### Scenario: Stop on failure

- **WHEN** step 2 returns the operation's own error with `on_error: stop`
- **THEN** the outcomes are `ok`, `failed`, `not_run`.

#### Scenario: Executor crash

- **WHEN** the executor raises during step 2 with `on_error: continue`
- **THEN** step 2 is `unknown` and step 3 is `not_run`.

### Requirement: Step outcomes without replay

The batch output SHALL report each step's cassette, operation ID, source and status (`ok`, `failed`, `unknown` or `not_run`) with its result, operation error or tama-dex error, and SHALL report `dispatched` true when any step was dispatched. tama-dex SHALL NOT retry any step.

#### Scenario: Unknown step

- **WHEN** a step's outcome is lost after dispatch
- **THEN** it is reported `unknown`
- **AND** tama-dex does not call the executor for it again.

### Requirement: Bounded batch telemetry

tama-dex SHALL emit a `[:tama_dex, :execute_batch]` span with the source, step count and count per status, and SHALL NOT store, log or emit step inputs, results or errors.

#### Scenario: Telemetry content

- **WHEN** a batch completes
- **THEN** the span metadata contains counts only.
