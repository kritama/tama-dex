defmodule TamaDEX.Batch do
  @moduledoc false

  alias TamaDEX.Batch.Reply
  alias TamaDEX.Error
  alias TamaDEX.Execute
  alias TamaDEX.ExecuteSchema
  alias TamaDEX.JSON
  alias TamaDEX.Telemetry

  @limit ExecuteSchema.limit()

  # The library and MCP handler share one closed request schema. Keep the
  # verified source alongside the result for the host's response envelope.
  def run(index, %{"steps" => steps} = request, opts) do
    count = bounded_count(steps)

    Telemetry.span([:tama_dex, :execute_batch], %{steps: count}, fn ->
      {result, source} = submit(index, request, opts)
      {{result, source}, metadata(count, source, result)}
    end)
  end

  defp bounded_count(steps) when is_list(steps) and length(steps) <= @limit, do: length(steps)
  defp bounded_count(steps) when is_list(steps), do: @limit
  defp bounded_count(_), do: 0

  defp submit(index, %{"steps" => steps} = request, opts) do
    cond do
      not valid_request?(request) ->
        {refuse(:invalid_arguments), nil}

      length(steps) > @limit ->
        {refuse(:batch_too_large), nil}

      true ->
        mode = if request["on_error"] == "continue", do: :continue, else: :stop
        preflight(index, steps, mode, Execute.options!(opts))
    end
  end

  defp valid_request?(request) do
    schema = JSON.compiled(:batch_input, ExecuteSchema.batch())
    JSON.data?(request) and JSONSchex.validate(schema, request) == :ok
  end

  defp preflight(index, steps, mode, options) do
    steps
    |> Enum.with_index(1)
    |> Enum.reduce_while([], fn {step, position}, checked ->
      case Execute.prepare(index, step["cassette"], step["operation_id"], step["input"], options) do
        {:ok, next} ->
          admit(checked, next, position)

        {:error, error, source} ->
          {:halt, {refuse(:batch_refused, %{step: position, kind: error.kind}), source}}
      end
    end)
    |> case do
      [_ | _] = checked -> dispatch(index, Enum.reverse(checked), mode)
      refusal -> refusal
    end
  end

  defp admit([first | _], next, position) when first.call.source != next.call.source,
    do: {:halt, {refuse(:mixed_sources, %{step: position}), nil}}

  defp admit(checked, next, _position), do: {:cont, [next | checked]}

  defp dispatch(index, [first | _] = checked, mode) do
    module = first.module
    pairs = Enum.map(checked, &{&1.call, &1.input})

    result =
      cond do
        function_exported?(module, :execute_batch, 2) ->
          reply = invoke(fn -> module.execute_batch(pairs, mode) end)
          Reply.normalize(reply, index, checked)

        Keyword.keyword?(first.call.opts) and first.call.opts[:batch_fallback] == :local and
            function_exported?(module, :validate_batch, 2) ->
          validation = invoke(fn -> module.validate_batch(pairs, mode) end)
          local(validation, index, checked, mode)

        true ->
          refuse(:not_batchable)
      end

    {result, first.call.source}
  end

  defp invoke(fun) do
    fun.()
  catch
    _, _ -> :invalid
  end

  defp local(:ok, index, checked, mode) do
    {entries, _halted} =
      checked
      |> Enum.with_index(1)
      |> Enum.map_reduce(false, fn
        {_, position}, true ->
          {{position, :not_run}, true}

        {step, position}, false ->
          outcome = Reply.checked_outcome(fn -> Execute.dispatch(index, step) end)
          status = Reply.status(outcome)
          halt = status == :unknown or (mode == :stop and status == :failed)
          {{position, outcome}, halt}
      end)

    {:outcomes, nil, entries}
  end

  defp local({:error, step, kind}, _index, checked, _mode)
       when is_integer(step) and step >= 1 and step <= length(checked) do
    case kind do
      :not_batchable ->
        refuse(:not_batchable, %{step: step})

      reason when reason in [:incompatible_target, :incompatible_provider] ->
        refuse(:batch_refused, %{step: step, kind: reason})

      _ ->
        refuse(:not_batchable)
    end
  end

  defp local(_, _, _, _), do: refuse(:not_batchable)

  defp refuse(kind, details \\ %{}) do
    message =
      case kind do
        :invalid_arguments -> "Expected a list of calls and a valid error mode."
        :batch_too_large -> "A batch accepts at most #{@limit} calls."
        :batch_refused -> "Step refused"
        :mixed_sources -> "All calls must use one routing source."
        :not_batchable -> "This batch cannot be executed."
      end

    {:refused, Error.new(kind, message, details)}
  end

  defp metadata(count, source, result) do
    counts = %{steps: count, ok: 0, failed: 0, unknown: 0, not_run: 0}
    counts = if source, do: Map.put(counts, :source, source), else: counts

    case result do
      {:outcomes, _, entries} ->
        Enum.reduce(entries, counts, fn {_, entry}, acc ->
          Map.update!(acc, Reply.status(entry), &(&1 + 1))
        end)

      _ ->
        counts
    end
  end
end
