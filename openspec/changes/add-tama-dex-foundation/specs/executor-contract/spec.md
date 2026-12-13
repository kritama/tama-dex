# Spec Delta

## ADDED Requirements

### Requirement: Executor behaviour

tama-dex SHALL define the `TamaDEX.Executor` behaviour as the only way
`execute` hands a validated call to a host.

- It MAY implement `execute_batch/2` for whole batches. Executors opting into
  sequential fallback MUST implement `validate_batch/2` as defined by `batch-execute`.
- It SHALL have one required callback, `execute(call, input)`, returning `{:ok, map}`
  or `{:error, map}`. Any other return value, or a map that isn't JSON data
  (string keys and JSON values, as decoded JSON), is reported as
  `invalid_output`.
- `call` SHALL be a `%TamaDEX.Call{}` with `cassette`, `source`,
  `operation_id`, `scopes`, `context` and `opts`.
- `scopes` SHALL be the same verified scopes tama-dex checked for the call,
  so the executor re-checks against exactly what tama-dex saw. tama-dex SHALL
  pass the list as the caller gave it: not sorted, deduplicated or filtered.
- `context` SHALL be the host term passed to `execute` (for the MCP handler,
  the caller), and `opts` the options given at registration.
- Input SHALL be passed already validated against the operation's input
  schema, and MUST NOT be altered by tama-dex.

#### Scenario: Executor receives the checked scopes

- **WHEN** a caller holding `["incus.read", "incus.delete"]` executes `incus_instance_delete` in the `opsmaru_incus` cassette
- **THEN** the executor's `call.scopes` is exactly `["incus.read", "incus.delete"]`, in the order given, with cassette `opsmaru_incus`, source `opsmaru_incus` and operation ID `incus_instance_delete`

### Requirement: Executor registration

Hosts SHALL register executors per source, as a map from source ID to a
module implementing `TamaDEX.Executor`, or `{module, opts}`.

- A source with no entry SHALL fail with `no_executor` before dispatch.
- An entry that is not a loaded module exporting `execute/2` SHALL fail with
  `no_executor` before dispatch, naming the source but not the module.
- The same registration SHALL serve every cassette carrying that source.

#### Scenario: Registration with options

- **WHEN** a host registers `%{"acme" => {MyHost.AcmeExecutor, authorizer: MyHost.Authorizer}}`
- **THEN** each dispatched call for source `acme` reaches `MyHost.AcmeExecutor.execute/2` with `call.opts` equal to `[authorizer: MyHost.Authorizer]`

#### Scenario: Module without the callback

- **WHEN** a source is registered to a module that does not export `execute/2`
- **THEN** execute returns `no_executor` with `dispatched: false`, and nothing is called

### Requirement: Hosts implement executors, producers stay independent

The behaviour SHALL be implemented by host adapter modules, not required of
producers.

- A producer library MUST NOT need tama_dex at runtime or compile time to be
  executable through tama-dex. It provides a profile document as data and its
  own run function.
- A host adapter SHALL translate a `TamaDEX.Call` into the producer's call,
  supplying host-only arguments such as authorization modules and the
  verified caller.
- tama-dex SHALL NOT define an Elixir protocol for this, because executors
  are chosen by source ID, not by the type of a value.

#### Scenario: Producer behind a host adapter

- **WHEN** a host registers an adapter module that calls a producer library's own run function with the host's authorization module, the verified caller from `call.context` and `call.scopes`
- **THEN** that producer's operations execute through tama-dex, while the producer library compiles without tama_dex
