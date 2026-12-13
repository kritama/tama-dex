# Tasks

## 1. Migrate the Elixir API

- [ ] 1.1 In a dedicated commit rename the full library and test trees to `TamaDEX`, including `MixProject`, `Index`, `Profile`, `MCP`, `Cassette`, `Executor`, `Call` and `Error`. Update paths, aliases, structs, behaviours, named `@impl`, types, child specs, coverage patterns and Dialyzer configuration. Clean-build and check the old API is absent.
- [ ] 1.2 Update README, docs, doctests, test fixtures, examples, project instructions and changelog with the breaking migration. Keep historical release records and the Mix task namespace. Test the command, both profile versions, existing cassettes, index reopening, search and single execution in a fresh host.

## 2. Batch execution

- [ ] 2.1 Extend `@execute_input`, output schemas, `@execute_kinds`, `TamaDEX.Error.kind` and `TamaDEX.MCP.handle_execute/4`. Exercise host schema validation and handler together for single, 1, 32, 33, empty, nested, extra-key, malformed and hybrid inputs.
- [ ] 2.2 Implement `TamaDEX.execute_batch/4` preflight and explicit local fallback eligibility. Prove no dispatch on late scope, confirmation, schema, registration, source or eligibility failures. Test aliases and mixed `exos` / `exos_skills` routes.
- [ ] 2.3 Implement optional `TamaDEX.Executor.execute_batch/2` and test one invocation, local stop and continue, invalid results and operation errors, exceptions, throws and exits. Assert that neither path retries.
- [ ] 2.4 Share response fixtures with Macus #87 and ExOS #13 for approval, refusal, pending, complete and interrupted batches. Validate the exact output schemas, preserved identity, short, lost, duplicate, out-of-range and reordered receipts, invalid tags and proven unstarted steps. Check status recovery never resubmits.
- [ ] 2.5 Verify bounded `[:tama_dex, :execute_batch]` metadata on success, rejection and interruption. Assert no payloads or IDs leak.

## 3. Release and adoption

- [ ] 3.1 Before publishing, verify Opsmaru Incus has constrained its dev/test dependency below 0.3.0. Test clean dependency resolution and its adapter suite.
- [ ] 3.2 Run `mise run check`, Dialyzer and `mix docs`. Test a clean package consumer. Prepare the 0.3.0 version and migration notes through the normal separately authorized release process.
- [ ] 3.3 After publication verify coordinated `~> 0.3.0` upgrades in Opsmaru Incus, Macus and ExOS, including lockfiles, adapters, compiled MCP wrappers and single-call regression tests. Verify remote capability gating before enabling batches.
