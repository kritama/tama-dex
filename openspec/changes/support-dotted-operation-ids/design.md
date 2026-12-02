# Dotted operation IDs

## Context

Dex validates the document profile in two stages. The JSON Schema defines both the path-key pattern and the `operationId` pattern. The Elixir validator checks exact path-suffix equality and duplicates. Separately, the MCP execute schema applies its own identifier pattern. Search, lookup and dispatch already use the literal ID stored under the cassette. The cassette manifest records one profile, and the reader currently accepts only the version returned by `Tama.Dex.Profile.profile/0`.

## Goals / Non-Goals

**Goals:** Carry an opt-in dotted ID from the producer document through cassette import, discovery and the host executor. Preserve version 1 documents, cassette reads and existing tool calls.

**Non-goals:** Changes to cassette or source naming, storage schema, authorization, tool inventory, or the host-owned execution model.

## Decisions

1. **Select the schema by the producer's declared profile.** Publish a sibling `tama-operations-2.schema.json` and choose the validator before processing operation entries. Keep version 1's schema and the meaning of the existing `Profile.profile/0` and `Profile.schema/0` APIs. Use the selected tag in the validated document and in diagnostics. Version 2 uses the existing ASCII ID alphabet within each dot-separated segment, with the existing total length cap. Both the path-key and operation ID schemas enforce that grammar.
2. **Pass IDs across the MCP boundary unchanged.** Use the version 2 grammar for the execute input, which is a superset of version 1 IDs. Keep cassette lookup, visibility checks, exact matches, duplicate detection and dispatch on the original string. A dot has no namespace meaning beyond the identifier grammar. `process.observe` and `process_observe` remain distinct entries even when full-text tokenization yields similar matches.
3. **Keep one declared operation profile per cassette file.** Derive the manifest tag from the validated source documents. Reject a mixed-profile build before replacing the destination. At verification, recognize both supported tags and validate each embedded document against its own declaration, including comparison with the manifest. This fits the existing `tama-cassette/1` manifest and leaves pinned copy and unpinned rebuild semantics intact. A host can import a version 1 cassette and a version 2 cassette into the same index.
4. **Keep the host responsible for execution.** The `search` and `execute` definitions and handlers stay in Dex. Use a fixture executor for acceptance, with no dependency on TamaMCP, ExOS, Opsmaru Incus or Macus.

## Risks / Trade-offs

| Risk | Mitigation |
| --- | --- |
| The three grammar checks diverge | Run the same valid and invalid ID cases against the path schema, operation ID schema and MCP tool input. Include matching and mismatched paths and the total length boundary. |
| Search tokenization produces similar candidates | Verify that an authorized exact match ranks first and that exact dispatch selects only the literal ID. Exercise a hidden match without the required scope. |
| An older reader receives a version 2 cassette | Document the first Dex release that reads version 2 and have producers opt in after their consumers upgrade. Older readers can continue to use version 1 artifacts. |
| Pinned and rebuilt imports disagree or an import trusts a mismatched profile | Verify both import modes and tampered-manifest rejection through the existing verifier. Keep the profile version separate from the unchanged cassette format and index schema versions. |

## Migration Plan

- Keep the current producer documents and release cassettes usable with the new Dex reader. Coordinate the version 2 contract with `opsmaru_incus` and Macus before either switches profiles.
- Once a host pins a release that reads version 2, its producers may publish version 2 documents or cassettes. ExOS can then preserve `process.observe` throughout catalog generation and tool execution.
- Hosts that roll back to an older Dex reader use their retained version 1 artifacts.

The [foundation change](../add-tama-dex-foundation/proposal.md) still holds the baseline requirements. Sync or archive that baseline before merging this change's deltas into the main specifications.
