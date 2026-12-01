# Support dotted operation IDs

## Why

ExOS uses namespaced capability IDs such as `process.observe`. Producers should be able to use the same identifier in their source, Dex search results and executor calls without maintaining a translation table.

## What Changes

- Add the opt-in `tama-operations/2` profile with dot-separated operation IDs. Retain the existing ID alphabet within each segment and the 128-character limit for the whole ID.
- Accept both operation profiles on the same host. Preserve the rules of `tama-operations/1` and keep existing operation IDs and cassettes valid.
- Make the MCP `execute` tool accept the dotted ID returned by search and pass it unchanged to the host executor. Preserve scope filtering and exact-ID semantics.
- Support `tama-operations/2` documents in the existing cassette format. Validate every embedded source against its declared operation profile.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `operation-profile` adds a versioned identifier grammar and retains validation of the existing profile.
- `mcp-tools` accepts dotted operation IDs in `execute` and verifies their scoped discovery and dispatch.
- `cassette` builds, verifies and imports cassettes for either supported profile.

## Impact

The change touches the profile schemas and validator, MCP tool schemas, cassette manifest handling, and their tests and documentation. The existing index stores literal IDs and both versions can share it. Coordinate adoption with `opsmaru_incus` and Macus. ExOS can opt in once it pins a Dex reader that supports the new profile. These deltas apply to the capabilities defined by [the foundation change](../add-tama-dex-foundation/proposal.md).
