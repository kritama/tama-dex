# Proposal

## Why

Hosts expose two tools, `search` and `execute`. A remote round trip per operation makes a short sequence expensive and prevents one decision over the whole plan. Hosts changing their executor integrations also need a stable Elixir namespace alongside the Tama application. Make both changes in one pre-1.0 migration.

## What Changes

- **BREAKING** Rename the public `Tama.Dex` namespace to `TamaDEX` in 0.3.0, including structs and behaviours. Remove the old module names. Keep the Hex package and OTP application `:tama_dex`, the command `mix tama.dex.cassette` and existing data formats.
- Add `TamaDEX.execute_batch/4` and a second input form for `TamaDEX.MCP.handle_execute/4`. Preflight 1–32 ordered calls to one source before any dispatch.
- Add optional `TamaDEX.Executor.execute_batch/2`. A remote host receives a single batch. Local executors opting into sequential fallback must first approve the whole batch through a side-effect-free `TamaDEX.Executor.validate_batch/2` check.
- Distinguish refusal, approval, pending work and indexed outcomes. Preserve uncertainty and never retry. Emit a bounded batch span.

## Capabilities

### New Capabilities

- `batch-execute` defines the 0.3.0 host migration, batch validation, executor callback, response and recovery rules.

### Modified Capabilities

- Update the active foundation and dotted-ID contracts to use the target namespace. Extend the executor and MCP contracts while preserving single-call semantics.

## Impact

[Macus #87](https://github.com/upmaru/macus/pull/87) and [ExOS #13](https://github.com/upmaru/exos/pull/13) migrate their wrappers and remote adapters together with the dependency bump. Migrate the Opsmaru Incus development and test dependency immediately after publication. Both operation profiles, cassette files, SQLite storage and the two MCP tool names stay compatible.

This PR specifies the work. Implementation, version changes and a separately authorized release follow.
