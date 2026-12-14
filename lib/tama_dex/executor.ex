defmodule TamaDEX.Executor do
  @moduledoc """
  The behaviour a host implements to run the operations of one source.

  tama-dex never performs an operation itself. After `TamaDEX.execute/5`
  has checked the caller's scopes, the confirmation field and the input
  schema, it calls the executor registered for the operation's source,
  exactly once, in the caller's process and with no deadline of its own.

  Executors are host adapter modules. A producer library publishes its
  profile document as data and keeps its own run function; it needs no
  tama_dex dependency. The host's adapter translates the call, adding
  host-only arguments such as an authorization module or the verified
  caller:

      defmodule MyHost.IncusExecutor do
        @behaviour TamaDEX.Executor

        @impl TamaDEX.Executor
        def execute(%TamaDEX.Call{} = call, input) do
          OpsmaruIncus.run(call.operation_id, input,
            authorizer: Keyword.fetch!(call.opts, :authorizer),
            caller: call.context,
            scopes: call.scopes
          )
        end
      end

  ## Registration

  Hosts pass executors to `TamaDEX.execute/5` as a map from source ID to a
  module, or `{module, opts}`:

      %{"opsmaru_incus" => {MyHost.IncusExecutor, authorizer: MyHost.Authorizer}}

  A missing entry, or a module that isn't loaded or doesn't export
  `execute/2`, fails with `:no_executor` before dispatch. One registration
  serves every cassette carrying that source.

  ## Results

  Return `{:ok, result}` or `{:error, error}`, each a JSON object: a map with
  string keys and JSON values, as decoded JSON. `result` must match the
  operation's `200` schema, and `error` its `default` schema when one is
  declared. Anything else is reported as `:invalid_output`.
  """

  alias TamaDEX.Call
  alias TamaDEX.Error

  @doc """
  Runs one validated call. `input` has already passed the operation's input
  schema, and is passed unaltered.
  """
  @callback execute(call :: Call.t(), input :: map()) :: {:ok, map()} | {:error, map()}

  @type mode :: :stop | :continue
  @type pair :: {Call.t(), map()}
  @type entry :: {pos_integer(), {:ok, map()} | {:error, map()} | :unknown | :not_run}
  @type batch_result :: batch_result(entry())
  @type batch_result(step) ::
          {:approval_required, map()}
          | {:refused, Error.t()}
          | {:pending, String.t()}
          | {:outcomes, String.t() | nil, [step]}

  @doc """
  Checks eligibility, common target and compatible provider, then submits
  the whole ordered batch at most once. Takes precedence over local fallback.

  Remote adapters must verify support before submission, bind the plan,
  verify approval digests and execution identity, and map stable step IDs
  to one-based indices. Only return a refusal for proven non-dispatch and
  `:not_run` for a provably untouched step. Use `:unknown` for uncertainty.
  Reserve a nil execution ID for synchronous local outcomes. The host owns
  status recovery, signing, authorization and idempotency.

  An approval has exactly four string keys: `execution_id`, `plan_id`,
  `step_id` and `plan_digest` (a `sha256:` prefix and 64 lowercase hex digits).
  Use nonblank UTF-8 identifiers of at most 256 bytes. A refusal must carry
  a safe message and only optional `:step` and `:kind` details. Never include
  transport errors, input values or results in a refusal.
  """
  @callback execute_batch([pair()], mode()) :: batch_result()

  @doc """
  Checks all pairs without side effects before sequential local execution.
  Requires a trusted registration of `{MyAdapter, batch_fallback: :local}`.
  Exclude interactive and owner-only operations and enforce target and
  provider compatibility from trusted host policy. Return the first
  ineligible one-based index. Only `:ok` permits any call to `execute/2`.
  """
  @callback validate_batch([pair()], mode()) ::
              :ok
              | {:error, pos_integer(),
                 :not_batchable | :incompatible_target | :incompatible_provider}

  @optional_callbacks execute_batch: 2, validate_batch: 2
end
