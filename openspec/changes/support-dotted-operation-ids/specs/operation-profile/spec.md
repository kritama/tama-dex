# Spec Delta

## MODIFIED Requirements

### Requirement: Tama operations profile document

tama-dex SHALL accept operation documents only in the Tama operations profile
of OpenAPI 3.1. Supported versions SHALL be `tama-operations/1` and
`tama-operations/2`, as defined in `docs/tama-operations-profile.md`.

A document MUST have:
- an `openapi` version matching `3.1.x`;
- `info.title` and `info.version`;
- `x-tama-profile` explicitly naming one supported version;
- an `x-tama-source` ID matching `^[a-z][a-z0-9_]{0,63}$`;
- only operation paths, and no `webhooks`.

The profile documentation, the published JSON Schema for each version in
`priv/profile/` and `Tama.Dex.Profile.validate/1` SHALL agree. The validator
SHALL use the declared profile and retain that version in the validated document.

#### Scenario: Valid producer document

- **WHEN** a producer passes a document that follows every profile rule
- **THEN** `Tama.Dex.Profile.validate/1` returns `{:ok, document}`, holding the source ID, version, digest and normalized operations

#### Scenario: Unknown profile version

- **WHEN** `x-tama-profile` is missing or names a version outside the supported set
- **THEN** validation fails with a stable `unsupported_profile` issue, and no operation is read

### Requirement: Operation entries

Each operation SHALL be the single `post` operation of path
`/operations/{operationId}`, whose suffix equals its `operationId`.

- In `tama-operations/1`, an `operationId` MUST match `^[a-z][a-z0-9_]{0,127}$`.
- In `tama-operations/2`, an `operationId` MUST be 1–128 ASCII characters in
  total. It MUST contain one or more nonempty segments separated by literal
  periods. Each segment MUST begin with a lowercase ASCII letter and continue
  with zero or more lowercase ASCII letters, digits or underscores.
- The full `operationId` MUST be unique within the document and MUST be
  preserved literally.
- `summary` (at most 120 characters) and `description` (at most 4096) MUST be
  present.
- The request body MUST be required and hold exactly one `application/json`
  object schema.
- `responses` MUST hold `200` and MAY hold `default`, each with an
  `application/json` schema, and no other keys.
- `x-tama-scopes` MUST be a non-empty array of unique scope tokens.
- `x-tama-destructive` MUST be a boolean.
- `x-tama-confirmation`, when present, MUST name a required top-level string
  property of the input schema and give a description of at most 256
  characters.
- `x-tama-bounds`, when present, MUST map snake_case keys to non-negative
  integers. They are informational and never enforced.
- `x-tama-identity`, when present, MUST list at most 8 unique top-level
  property names declared by the `200` or `default` schema.
- Unknown `x-tama-*` keys MUST be rejected. Other `x-<prefix>-*` extensions
  SHALL be kept as opaque metadata of at most 16 KiB per operation.
- A schema's top-level `type`, `properties` and `required`, and a property's
  type, SHALL be read from that schema's own keywords, after following a
  schema that is only a `$ref` (plus annotations) to its target in
  `#/components/schemas/`. Keywords inside `allOf`, `anyOf`, `oneOf`, `not`,
  `if`/`then`/`else` and `$defs` SHALL NOT be consulted.

#### Scenario: Path and identifier disagree

- **WHEN** path `/operations/incus_instance_list` holds `operationId` `incus_instance_get`
- **THEN** validation fails with an issue pointing at that operation

#### Scenario: Confirmation names a missing field

- **WHEN** `x-tama-confirmation.field` is not a required string property of the input schema
- **THEN** validation fails with an `invalid_confirmation` issue

#### Scenario: Input schema by reference

- **WHEN** the request body schema is `{"$ref": "#/components/schemas/DeleteImage"}`, and that component is an object schema with a required string property `confirm`
- **THEN** the object-schema and confirmation rules pass for `confirm`

#### Scenario: Properties only inside a composition

- **WHEN** an input schema declares `confirm` only inside `allOf`, and the operation names `confirm` as its confirmation field
- **THEN** validation fails with an `invalid_confirmation` issue

#### Scenario: Producer extension preserved

- **WHEN** an operation carries `x-opsmaru-requires`
- **THEN** it is preserved and returned with that operation's full detail, and never used for search ranking or authorization

#### Scenario: Opt in to a dotted operation ID

- **WHEN** a `tama-operations/2` document declares `process.observe` at `/operations/process.observe`
- **THEN** validation accepts the entry and preserves `process.observe` as its operation ID

#### Scenario: Existing profile applies its own identifier rules

- **WHEN** a `tama-operations/1` document declares `process.observe` at `/operations/process.observe`
- **THEN** validation rejects the entry under the rules of `tama-operations/1`

#### Scenario: Malformed or oversized identifier

- **WHEN** a `tama-operations/2` document declares an ID or path suffix with an empty segment, a segment beginning with a digit, disallowed characters, or an ID longer than 128 characters
- **THEN** validation reports an issue for the invalid field and returns no validated document

#### Scenario: A dotted ID differs from an underscore ID

- **WHEN** distinct entries in a `tama-operations/2` document declare `process.observe` and `process_observe` at their respective matching paths
- **THEN** validation preserves both exact identifiers as distinct entries
