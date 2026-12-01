# Tasks

## 1. Versioned operation profiles

- [x] 1.1 Publish the version 2 JSON Schema and select schemas from the declared profile while retaining the version 1 schema and default accessors. Verify accepted documents report their declared version, version 1 fixtures still pass and unsupported tags return `unsupported_profile`.
- [x] 1.2 Document and test the identifier grammar in both profiles. Cover literal dotted IDs, coexistence with underscore IDs, malformed segments, the 128-character limit, path-suffix mismatch and duplicate IDs.

## 2. Cassette build and import

- [x] 2.1 Derive the manifest profile from the validated source documents and verify it against every embedded document. Test deterministic builds for version 2, rejection of a mixed-profile build with the destination preserved, and rejection of an altered manifest.
- [x] 2.2 Verify a version 1 cassette built by a pre-change Dex release and a version 2 cassette can be imported into the same fresh index. Compare IDs and scoped search results for pinned copy and unpinned rebuild of the dotted cassette, and document reader compatibility and producer opt-in.

## 3. MCP tool contract

- [x] 3.1 Update the execute input schema to accept both profiles' operation IDs. Exercise the same identifier boundary cases used by the profile tests and confirm that malformed IDs fail before lookup.
- [x] 3.2 Run the scoped round trip from a built cassette through MCP search and execute with a fixture host executor. Verify exact-match ranking against an underscore neighbor, preservation of the dotted ID through dispatch and response, and zero dispatch for a caller without the required scope.

## 4. Integration checks

- [x] 4.1 Run `mise run check`, Dialyzer and `mix docs` using the pinned toolchain. Verify the opt-in example and compatibility guidance against the tested profile and cassette behavior.
