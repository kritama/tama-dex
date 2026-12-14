defmodule TamaDEX.Batch.Reply do
  @moduledoc false

  alias TamaDEX.Error
  alias TamaDEX.Execute

  @id_limit TamaDEX.ExecuteSchema.id_limit()
  @digest ~r/\Asha256:[0-9a-f]{64}\z/
  @refusals [:batch_refused, :mixed_sources, :not_batchable, :batch_too_large]

  def normalize({:approval_required, approval} = reply, _index, checked) do
    if approval?(approval), do: reply, else: lost(checked)
  end

  def normalize({:refused, %Error{dispatched: false, kind: kind} = error}, _index, checked)
      when kind in @refusals do
    if valid_refusal?(error, length(checked)) do
      {:refused, Error.new(kind, error.message, error.details)}
    else
      lost(checked)
    end
  end

  def normalize({:pending, id} = reply, _index, checked) do
    if identifier?(id), do: reply, else: lost(checked)
  end

  def normalize({:outcomes, id, entries}, index, checked) do
    if is_nil(id) or identifier?(id) do
      receipts = collect(entries, length(checked), %{})

      results =
        Enum.with_index(checked, fn step, i ->
          position = i + 1
          {position, validate(Map.get(receipts, position), index, step)}
        end)

      {:outcomes, id, results}
    else
      lost(checked)
    end
  end

  def normalize(_reply, _index, checked), do: lost(checked)

  defp lost(checked), do: {:outcomes, nil, Enum.map(1..length(checked), &{&1, :unknown})}

  defp identifier?(id) do
    is_binary(id) and byte_size(id) in 1..@id_limit and String.valid?(id) and
      String.trim(id) != ""
  end

  defp approval?(
         %{"execution_id" => id, "plan_id" => plan, "plan_digest" => digest, "step_id" => step} =
           approval
       )
       when map_size(approval) == 4 do
    identifier?(id) and identifier?(plan) and identifier?(step) and
      is_binary(digest) and Regex.match?(@digest, digest)
  end

  defp approval?(_), do: false

  # Never forward arbitrary adapter details or an unverified dispatch claim.
  defp valid_refusal?(%{message: message, details: details}, size)
       when is_binary(message) and is_map(details) do
    identifier?(message) and Map.keys(details) -- [:step, :kind] == [] and
      valid_step?(Map.get(details, :step, 1), size) and
      valid_reason?(Map.get(details, :kind, :batch_refused))
  end

  defp valid_refusal?(_, _), do: false

  defp valid_step?(step, size), do: is_integer(step) and step >= 1 and step <= size

  defp valid_reason?(reason) when reason in [nil, true, false], do: false
  defp valid_reason?(reason) when is_atom(reason), do: valid_reason?(Atom.to_string(reason))

  # These causes imply possible dispatch, even inside a refusal envelope.
  defp valid_reason?(reason) when reason in ["dispatch_failed", "invalid_output"], do: false

  defp valid_reason?(reason) when is_binary(reason),
    do: Regex.match?(~r/\A[a-z][a-z0-9_]{0,63}\z/, reason)

  defp valid_reason?(_), do: false

  # Retain at most one slot per request. A duplicate poisons just that slot.
  defp collect([{position, receipt} | rest], size, acc)
       when is_integer(position) and position >= 1 and position <= size do
    collect(rest, size, Map.update(acc, position, receipt, fn _ -> :unknown end))
  end

  # A malformed tuple can still contradict another receipt for the same index.
  defp collect([entry | rest], size, acc) when is_tuple(entry) and tuple_size(entry) > 0 do
    position = elem(entry, 0)
    acc = if valid_step?(position, size), do: Map.put(acc, position, :unknown), else: acc
    collect(rest, size, acc)
  end

  defp collect([_ | rest], size, acc), do: collect(rest, size, acc)
  defp collect([], _size, acc), do: acc
  defp collect(_, _, _), do: %{}

  defp validate(:not_run, _index, _step), do: :not_run

  defp validate(reply, index, step) do
    checked_outcome(fn -> Execute.receipt(index, step, reply) end)
  end

  # A validation failure after dispatch (for example a stopped schema
  # cache) cannot establish that the operation failed or did not run.
  def checked_outcome(check) do
    outcome(check.())
  catch
    _, _ -> :unknown
  end

  defp outcome({:ok, %{result: result}}), do: {:ok, result}

  defp outcome({:error, %Error{kind: :invalid_output, details: %{identity: identity}} = error})
       when map_size(identity) > 0,
       do: {:unknown, error}

  defp outcome({:error, %Error{}}), do: :unknown
  defp outcome({:error, %{operation_error: error}}), do: {:error, error}

  def status({:ok, _}), do: :ok
  def status({:error, _}), do: :failed
  def status({:unknown, _}), do: :unknown
  def status(status) when status in [:unknown, :not_run], do: status
end
