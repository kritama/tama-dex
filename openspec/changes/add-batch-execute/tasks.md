# Tasks

## 1. Migrate the Elixir API

- [x] 1.1 In a dedicated commit rename the full library and test trees to `TamaDEX`, including `MixProject`, `Index`, `Profile`, `MCP`, `Cassette`, `Executor`, `Call` and `Error`. Update paths, aliases, structs, behaviours, named `@impl`, types, child specs, coverage patterns and Dialyzer configuration. Clean-build and check the old API is absent.
- [x] 1.2 Update README, docs, doctests, test fixtures, examples, project instructions and changelog with the breaking migration. Keep historical release records and the Mix task namespace. Test the command, both profile versions, existing cassettes, index reopening, search and single execution in a fresh host.

## 2. Batch execution

- [x] 2.1 Extend `@execute_input`, output schemas, `@execute_kinds`, `TamaDEX.Error.kind` and `TamaDEX.MCP.handle_execute/4`. Exercise host schema validation and handler together for single, 1, 32, 33, empty, nested, extra-key, malformed and hybrid inputs.
- [x] 2.2 Implement `TamaDEX.execute_batch/4` preflight. Prove no dispatch on late scope, confirmation, schema, registration or source failures. Test aliases and mixed `exos` / `exos_skills` routes.
- [x] 2.3 Require local opt-in and `TamaDEX.Executor.validate_batch/2` for sequential fallback. In both modes spy on one full ordered validation and zero `execute/2` calls when step 3 is ineligible. Assert `not_batchable`, step 3 and `dispatched: false`. Test missing opt-in or callback, malformed and exceptional replies, target and provider mismatch, and success using the same pairs. Verify `execute_batch/2` takes precedence when both callbacks exist.
- [x] 2.4 Implement optional `TamaDEX.Executor.execute_batch/2` and test one invocation, local stop and continue, invalid results and operation errors, exceptions, throws and exits. Assert that neither path retries.
- [x] 2.5 Share response fixtures with Macus #87 and ExOS #13 for approval, refusal, pending, complete and interrupted batches. Validate the exact output schemas, preserved identity, short, lost, duplicate, out-of-range and reordered receipts, invalid tags and proven unstarted steps. Check status recovery never resubmits.
- [x] 2.6 Verify bounded `[:tama_dex, :execute_batch]` metadata on success, rejection and interruption. Assert no payloads or IDs leak.

## 3. Release and adoption

- [ ] 3.1 Immediately after publication, verify Opsmaru Incus has upgraded its dev/test dependency to `~> 0.3.0`, migrated its adapters and updated its lockfile. Test clean dependency resolution and its adapter suite.
- [x] 3.2 Run `mise run check`, Dialyzer and `mix docs`. Test a clean package consumer. Prepare the 0.3.0 version and migration notes through the normal separately authorized release process.
- [ ] 3.3 After publication verify coordinated `~> 0.3.0` upgrades in Opsmaru Incus, Macus and ExOS, including lockfiles, adapters, compiled MCP wrappers and single-call regression tests. Verify remote capability gating before enabling batches.
