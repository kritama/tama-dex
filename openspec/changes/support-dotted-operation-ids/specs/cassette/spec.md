# Spec Delta

## MODIFIED Requirements

### Requirement: Cassette build

`Tama.Dex.Cassette.build/3` and `mix tama.dex.cassette` SHALL build a
`tama-cassette/1` file holding one cassette, with a required name and version,
from one or more profile documents given as zero-arity functions or JSON
files.

- Every document SHALL be validated, and sources or IDs duplicated within the
  cassette SHALL be rejected before writing.
- The file SHALL hold the current index tables, a manifest (format, cassette
  name and version, tama-dex version, index schema version, SQLite version,
  profile, content digest) and each source's canonical document with its
  digest. The manifest's profile SHALL match the declared profile of every
  document in the file. A build supplied with mixed profile versions SHALL
  fail with a profile mismatch error before replacing the destination.
- It MUST NOT store wall-clock time.
- It SHALL be written to a temporary file and renamed into place.
- It SHALL reject an empty document list, and a file larger than
  verification accepts (64 MiB), without replacing the destination.
- The task SHALL print the content digest and the file's SHA-256.

#### Scenario: Producer CI build

- **WHEN** a producer's CI runs `mix tama.dex.cassette --name acme --version 1.0.0 --document Acme.Operations.openapi --file priv/acme-native.json --output acme-1.0.0.tama-cassette`
- **THEN** one `acme` cassette holding both sources is written, and its content digest and SHA-256 are printed

#### Scenario: Reproducible content

- **WHEN** the same documents are built twice with the same tama-dex version
- **THEN** both cassettes have the same content digest

#### Scenario: New profile recorded in the cassette manifest

- **WHEN** a producer builds a cassette from `tama-operations/2` documents that include `process.observe`
- **THEN** the cassette manifest names `tama-operations/2` and the embedded documents preserve their operation IDs

#### Scenario: Mixed profiles in one cassette build

- **WHEN** a build receives one `tama-operations/1` source and one `tama-operations/2` source
- **THEN** the build fails with a profile mismatch error and leaves any existing destination intact

### Requirement: Cassette verification

`Tama.Dex.Cassette.verify/2` SHALL treat a cassette as untrusted input. It
SHALL:
- reject files over 64 MiB before opening;
- read the file once into an in-memory snapshot, and run every later check
  and any row copy against that snapshot, never the path again;
- check the file's SHA-256 when the host gives one;
- open the snapshot as a private in-memory database, with extension loading
  disabled and queries only;
- require `sqlite_master` to contain exactly the expected tables, indexes and
  FTS shadow tables, with no triggers or views;
- check the manifest format, cassette name and supported profile version;
- recompute every embedded document's digest and the content digest;
- validate every embedded document against its declared supported profile
  and require that declaration to equal the manifest profile.

#### Scenario: Altered document

- **WHEN** an embedded document no longer matches its recorded digest
- **THEN** verification fails, and nothing is imported

#### Scenario: File replaced during import

- **WHEN** a pinned cassette file is replaced on disk after it was read
- **THEN** verification and any copied rows still come from the snapshot whose SHA-256 matched the pin

#### Scenario: Trigger in cassette

- **WHEN** a cassette contains a trigger or view
- **THEN** verification fails before any row is read

#### Scenario: Manifest profile disagrees with a valid document

- **WHEN** a cassette names a supported profile in its manifest but contains a valid document declaring the other supported profile
- **THEN** verification rejects the cassette and nothing is imported

### Requirement: Cassette import

`Tama.Dex.import/3` SHALL verify a cassette, then replace the whole cassette
of that name in one transaction, under the manifest name or the host's `as:`
name.

- It SHALL copy prebuilt rows only when the host supplied a matching SHA-256
  pin and the cassette's index schema version equals the index's.
- In every other case it SHALL rebuild from the embedded documents.
- Sources and operations absent from the new cassette SHALL be removed. Other
  cassettes MUST NOT change.
- Importing the same content digest again SHALL report `changed: false` and
  write nothing.
- It SHALL report the cassette, version, mode, `changed` and sources.
- It SHALL emit `[:tama_dex, :import, :start | :stop | :exception]`
  telemetry, with metadata limited to the cassette, version, mode,
  `changed`, counts and duration, never the file path or document content.
- A host MAY import several cassettes into one index.
- It SHALL honour the `timeout` and `async` options of the startup-bounded
  indexing requirement.
- tama-dex MUST NOT download cassettes. Hosts supply local files.

#### Scenario: Pinned release cassette

- **WHEN** Macus imports `opsmaru_incus-0.2.0.tama-cassette` with the SHA-256 published for that release
- **THEN** both sources are installed in copy mode and are searchable immediately

#### Scenario: Several cassettes in one index

- **WHEN** Macus imports the `opsmaru_incus` cassette and then a second cassette named `macus`
- **THEN** both are installed side by side, searchable together, and the first import is unaffected by the second

#### Scenario: Upgrade drops an operation

- **WHEN** a host imports `opsmaru_incus` 0.3.0 over 0.2.0, and 0.3.0 no longer has one operation
- **THEN** that operation is gone, the rest are replaced atomically, and other cassettes are unchanged

#### Scenario: Name collision between producers

- **WHEN** a host imports a third-party cassette whose manifest name is also `macus`, passing `as: "acme"`
- **THEN** it is installed as `acme`, and the existing `macus` cassette is unchanged

#### Scenario: Unpinned cassette with tampered rows

- **WHEN** a cassette's operation rows grant different scopes from its embedded documents and the host gave no pin
- **THEN** import rebuilds from the verified documents, and the indexed scopes match the documents

#### Scenario: Older index schema

- **WHEN** a pinned cassette was built with a different index schema version
- **THEN** import rebuilds from its embedded documents, and reports rebuild mode

#### Scenario: Profile versions are searchable side by side

- **WHEN** a host imports an existing `tama-operations/1` cassette and a `tama-operations/2` cassette under distinct names
- **THEN** both are available under their original operation IDs. Importing the dotted cassette with or without a digest pin preserves the same IDs and scope-filtered search results.
