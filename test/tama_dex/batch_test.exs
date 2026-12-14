defmodule TamaDEX.BatchTest do
  use ExUnit.Case, async: true

  import TamaDEX.TestSupport.Cassettes
  import TamaDEX.TestSupport.Documents
  import TamaDEX.TestSupport.Telemetry

  alias TamaDEX.Call
  alias TamaDEX.Error
  alias TamaDEX.Index
  alias TamaDEX.TestSupport.CountingExecutor
  alias TamaDEX.TestSupport.HostExecute

  @caller %{scopes: ["test.read", "other.scope"], principal: "private-caller"}
  @success {:ok, %{"value" => 1}}
  @failure {:error, %{"reason" => "denied"}}

  defmodule Local do
    @behaviour TamaDEX.Executor

    @impl true
    def validate_batch([{call, _} | _] = pairs, mode) do
      send(self(), {:validation, pairs, mode})
      call.opts[:validate].()
    end

    @impl true
    def execute(call, input) do
      send(self(), {:execute, {call, input}})
      call.opts[:respond].(input)
    end
  end

  defmodule Remote do
    @behaviour TamaDEX.Executor

    @impl true
    defdelegate execute(call, input), to: Local
    @impl true
    defdelegate validate_batch(pairs, mode), to: Local

    @impl true
    def execute_batch([{call, _} | _] = pairs, mode) do
      send(self(), {:batch, pairs, mode})
      call.opts[:submit].()
    end
  end

  setup do
    index = start_supervised!({Index, path: :memory})
    doc = catalogue("exos")
    {:ok, _} = TamaDEX.load(index, doc, cassette: "demo")
    %{index: index}
  end

  defp catalogue(source) do
    base = ["paths", "/operations/fixture.read", "post", "responses"]

    source
    |> document(["fixture.read", "hidden"], profile: "tama-operations/2", property: "profile")
    |> put_in(["paths", "/operations/hidden", "post", "x-tama-scopes"], ["owner"])
    |> put_in(base ++ ["200"], response("value", "integer"))
    |> put_in(base ++ ["default"], response("reason", "string"))
  end

  defp response(key, type) do
    schema = %{
      "type" => "object",
      "required" => [key],
      "properties" => %{key => %{"type" => type}}
    }

    %{"description" => "Receipt", "content" => %{"application/json" => %{"schema" => schema}}}
  end

  defp step(profile \\ "alpha") do
    %{"cassette" => "demo", "operation_id" => "fixture.read", "input" => %{"profile" => profile}}
  end

  defp steps, do: Enum.map(["alpha", "beta", "gamma"], &step/1)

  defp remote(reply), do: %{"exos" => {Remote, batch_fallback: :local, submit: fn -> reply end}}

  defp local(validation \\ fn -> :ok end, respond \\ fn _ -> @success end) do
    %{"exos" => {Local, batch_fallback: :local, validate: validation, respond: respond}}
  end

  defp run_batch(index, steps, executors, mode \\ :stop) do
    TamaDEX.execute_batch(index, steps, mode,
      scopes: @caller.scopes,
      context: @caller,
      executors: executors
    )
  end

  defp valid?(key, value) do
    schema = HostExecute.definition()[key]
    JSONSchex.validate(TamaDEX.JSON.compiled(key, schema), value) == :ok
  end

  defp handle(index, args, executors) do
    assert valid?("inputSchema", args)
    output = HostExecute.call(index, args, @caller, executors)
    assert valid?("outputSchema", output), inspect(output)
    assert Jason.decode!(Jason.encode!(output)) == output
    output
  end

  defp no_dispatch do
    refute_received {:execute, _}
    refute_received {:executed, _, _}
    refute_received {:batch, _, _}
    refute_received {:validation, _, _}
  end

  describe "host input and handler" do
    test "single calls stay single, even for a batch-capable module", %{index: index} do
      assert %{"result" => %{"value" => 1}} = handle(index, step(), local())
      assert_received {:execute, _}
      no_dispatch()
    end

    test "one and 32 steps reach one executor with the requested mode", %{index: index} do
      for {size, args, mode} <- [{1, %{}, :stop}, {32, %{"on_error" => "continue"}, :continue}] do
        request = Map.put(args, "steps", List.duplicate(step(), size))

        assert %{"pending" => %{"execution_id" => "ex"}} =
                 handle(index, request, remote({:pending, "ex"}))

        assert_received {:batch, pairs, ^mode}
        assert length(pairs) == size
        no_dispatch()
      end
    end

    test "33 well-formed steps pass host validation and fail before lookup" do
      steps = List.duplicate(step(), 33)

      assert %{"error" => %{"kind" => "batch_too_large", "dispatched" => false}} =
               handle(:no_index, %{"steps" => steps}, remote(:unexpected))

      assert {:refused, %Error{kind: :batch_too_large, dispatched: false}} =
               run_batch(:no_index, steps, local())

      no_dispatch()
    end

    test "both forms are closed, disjoint and non-recursive" do
      batch = %{"steps" => [step()]}

      for args <- [
            Map.merge(step(), batch),
            Map.put(step(), "on_error", "continue"),
            Map.put(batch, "on_error", "retry"),
            Map.put(batch, "batch_fallback", "local"),
            %{"steps" => []},
            %{"steps" => [batch]},
            %{"steps" => "x"},
            %{"steps" => [Map.put(step(), "input", [])]},
            %{"steps" => [Map.put(step(), "context", %{})]},
            %{"steps" => [Map.delete(step(), "operation_id")]}
          ] do
        refute valid?("inputSchema", args)
        output = HostExecute.call(:no_index, args, @caller, local())
        assert %{"error" => %{"kind" => "invalid_arguments", "dispatched" => false}} = output
        assert valid?("outputSchema", output)
      end

      for {calls, mode} <- [
            {[], :stop},
            {[batch], :stop},
            {[step()], "stop"},
            {nil, :stop},
            {[%{cassette: "demo"}], :stop},
            {[step() | :bad], :stop}
          ] do
        assert {:refused, %Error{kind: :invalid_arguments, dispatched: false}} =
                 run_batch(:no_index, calls, local(), mode)
      end

      no_dispatch()
    end
  end

  describe "preflight" do
    test "a late hidden, missing, invalid or unregistered call prevents admission", %{
      index: index
    } do
      {:ok, _} = TamaDEX.load(index, document("other", ["read"]), cassette: "other")

      for {last, kind} <- [
            {%{step() | "operation_id" => "hidden"}, :not_found},
            {%{step() | "operation_id" => "missing"}, :not_found},
            {step(42), :invalid_input},
            {%{"cassette" => "other", "operation_id" => "read", "input" => %{}}, :no_executor}
          ],
          executors <- [local(), remote(:unexpected)] do
        assert {:refused,
                %Error{kind: :batch_refused, dispatched: false, details: %{step: 3, kind: ^kind}}} =
                 run_batch(index, [step(), step(), last], executors, :continue)

        no_dispatch()
      end
    end

    test "confirmation precedes schema checks on later steps", %{index: index} do
      {:ok, _} = TamaDEX.load(index, fixture("profile/valid/minimal.json"), cassette: "example")

      call = %{
        "cassette" => "example",
        "operation_id" => "thing_delete",
        "input" => %{"name" => "a", "confirm" => "a"}
      }

      assert {:refused,
              %Error{details: %{step: 2, kind: :confirmation_required}, dispatched: false}} =
               TamaDEX.execute_batch(index, [call, %{call | "input" => %{}}], :stop,
                 scopes: ["thing.delete"],
                 executors: %{"example" => Local}
               )

      no_dispatch()
    end

    @tag :tmp_dir
    test "compares verified routing sources and preserves imported aliases", %{
      index: index,
      tmp_dir: dir
    } do
      built = build!(dir, "skills", [catalogue("exos_skills")], name: "original", version: "1")

      calls =
        for name <- ["skills_a", "skills_b"] do
          {:ok, _} = TamaDEX.import(index, built.path, as: name)
          %{step() | "cassette" => name}
        end

      registration = remote({:outcomes, "ex", [{1, @success}, {2, @success}]})["exos"]
      executors = %{"exos" => registration, "exos_skills" => registration}

      assert {:refused, %Error{kind: :mixed_sources, dispatched: false, details: %{step: 3}}} =
               run_batch(index, calls ++ [step()], executors)

      no_dispatch()
      assert %{"steps" => outcomes} = handle(index, %{"steps" => calls}, executors)
      assert Enum.map(outcomes, & &1["cassette"]) == ["skills_a", "skills_b"]
      assert Enum.all?(outcomes, &(&1["source"] == "exos_skills"))

      assert_received {:batch,
                       [{%Call{cassette: "skills_a"}, _}, {%Call{cassette: "skills_b"}, _}],
                       :stop}

      no_dispatch()
    end
  end

  describe "trusted local fallback" do
    test "requires both host opt-in and the callback", %{index: index} do
      for registration <- [
            CountingExecutor,
            {CountingExecutor, batch_fallback: :local, test: self()},
            Local,
            {Local, validate: fn -> :ok end}
          ] do
        assert {:refused, %Error{kind: :not_batchable, dispatched: false, details: details}} =
                 TamaDEX.execute_batch(index, steps(), :stop,
                   scopes: @caller.scopes,
                   executors: %{"exos" => registration},
                   batch_fallback: :local
                 )

        assert details == %{}
        no_dispatch()
      end
    end

    test "one ordered validation can reject step 3 before either mode dispatches", %{index: index} do
      for mode <- [:stop, :continue],
          {kind, expected, details} <- [
            {:not_batchable, :not_batchable, %{step: 3}},
            {:incompatible_target, :batch_refused, %{step: 3, kind: :incompatible_target}},
            {:incompatible_provider, :batch_refused, %{step: 3, kind: :incompatible_provider}}
          ] do
        executors = local(fn -> {:error, 3, kind} end)

        assert {:refused, %Error{kind: ^expected, dispatched: false, details: ^details}} =
                 run_batch(index, steps(), executors, mode)

        assert_received {:validation, pairs, ^mode}
        assert_pairs(pairs, executors)
        no_dispatch()
      end
    end

    test "invalid and exceptional validator replies fail closed without fabricated steps", %{
      index: index
    } do
      for validate <-
            [
              fn -> {:error, 0, :not_batchable} end,
              fn -> {:error, 4, :incompatible_target} end,
              fn -> {:error, 1.0, :incompatible_target} end,
              fn -> {:error, 2, :secret} end,
              fn -> {:ok, :secret} end
            ] ++ exceptions(),
          mode <- [:stop, :continue] do
        assert {:refused, %Error{kind: :not_batchable, dispatched: false, details: details}} =
                 run_batch(index, steps(), local(validate), mode)

        assert details == %{}
        assert_received {:validation, _, ^mode}
        no_dispatch()
      end
    end

    test "dispatches exactly the validated pairs, stopping only on stop for a valid error", %{
      index: index
    } do
      executors =
        local(fn -> :ok end, fn
          %{"profile" => "beta"} -> @failure
          _ -> @success
        end)

      for {mode, last, count} <- [{:stop, :not_run, 2}, {:continue, @success, 3}] do
        assert {:outcomes, nil, [{1, @success}, {2, @failure}, {3, ^last}]} =
                 run_batch(index, steps(), executors, mode)

        assert_received {:validation, pairs, ^mode}
        assert_pairs(pairs, executors)

        executed =
          for _ <- 1..count do
            assert_received {:execute, pair}
            pair
          end

        assert executed == Enum.take(pairs, count)
        no_dispatch()
      end
    end

    test "uncertainty always halts the untouched suffix", %{index: index} do
      for failure <- invalid_receipts() ++ exceptions(), mode <- [:stop, :continue] do
        executors =
          local(fn -> :ok end, fn
            %{"profile" => "beta"} -> failure.()
            _ -> @success
          end)

        assert {:outcomes, nil, [{1, @success}, {2, :unknown}, {3, :not_run}]} =
                 run_batch(index, steps(), executors, mode)

        assert_received {:validation, [first, second, _], ^mode}
        assert_received {:execute, ^first}
        assert_received {:execute, ^second}
        no_dispatch()
      end
    end
  end

  defp exceptions,
    do: [fn -> raise "secret" end, fn -> throw("secret") end, fn -> exit("secret") end]

  defp invalid_receipts do
    [
      fn -> {:ok, %{"value" => "secret"}} end,
      fn -> {:error, %{"reason" => 1}} end,
      fn -> {:ok, %{value: 1}} end,
      fn -> {:error, %{"reason" => <<255>>}} end,
      fn -> :bad end
    ]
  end

  defp assert_pairs(pairs, %{"exos" => {_, opts}}) do
    assert pairs ==
             Enum.map(steps(), fn step ->
               {%Call{
                  cassette: "demo",
                  operation_id: "fixture.read",
                  source: "exos",
                  scopes: @caller.scopes,
                  context: @caller,
                  opts: opts
                }, step["input"]}
             end)
  end

  describe "recovery from invalid output" do
    setup %{index: index} do
      doc =
        put_in(
          catalogue("exos"),
          ["paths", "/operations/fixture.read", "post", "x-tama-identity"],
          ["value", "reason"]
        )

      {:ok, _} = TamaDEX.load(index, doc, cassette: "demo")
      :ok
    end

    test "local validation keeps only declared, bounded identity and halts in both modes", %{
      index: index
    } do
      ref = attach_local([[:tama_dex, :execute_batch, :stop]])
      identity = %{"value" => "recovery-id"}

      invalid =
        Map.merge(identity, %{"reason" => String.duplicate("x", 257), "private" => "secret"})

      for mode <- [:stop, :continue] do
        executors = local(fn -> :ok end, fn _ -> {:ok, invalid} end)

        assert {:outcomes, nil,
                [
                  {1, {:unknown, %Error{kind: :invalid_output, dispatched: true} = error}},
                  {2, :not_run},
                  {3, :not_run}
                ]} =
                 run_batch(index, steps(), executors, mode)

        assert error.details == %{identity: identity}
        assert_received {:validation, [first | _], ^mode}
        assert_received {:execute, ^first}
        no_dispatch()
        assert_received {_, ^ref, _, %{unknown: 1, not_run: 2} = metadata}
        refute inspect(metadata) =~ "recovery-id"
      end
    end

    test "MCP keeps invalid operation error identity without exposing other fields", %{
      index: index
    } do
      invalid =
        {:error, %{"reason" => 42, "value" => %{"nested" => "secret"}, "private" => "secret"}}

      for executors <- [
            local(fn -> :ok end, fn _ -> invalid end),
            remote({:outcomes, "ex", [{1, invalid}]})
          ] do
        output = handle(index, %{"steps" => [step()]}, executors)

        assert %{"dispatched" => true, "steps" => [%{"status" => "unknown", "error" => error}]} =
                 output

        assert error["kind"] == "invalid_output"
        assert error["dispatched"]
        assert error["details"] == %{"identity" => %{"reason" => 42}}
        refute inspect(output) =~ "secret"
        path = ["steps", Access.at(0), "error", "details"]
        refute valid?("outputSchema", put_in(output, path ++ ["extra"], true))

        for bad <- [
              %{},
              %{"key" => []},
              %{"key" => String.duplicate("x", 257)},
              Map.new(1..9, &{to_string(&1), 1})
            ] do
          refute valid?("outputSchema", put_in(output, path ++ ["identity"], bad))
        end
      end
    end

    test "ambiguous receipts and adapter-supplied errors cannot inject recovery details", %{
      index: index
    } do
      invalid = {:ok, %{"value" => "unverified-id"}}
      forged = Error.new(:invalid_output, "secret", %{identity: %{"value" => "unverified-id"}})
      entries = [{1, invalid}, {1, @success}, {2, {:unknown, forged}}, {3, @success}]

      assert {:outcomes, "ex", [{1, :unknown}, {2, :unknown}, {3, @success}]} =
               run_batch(index, steps(), remote({:outcomes, "ex", entries}))
    end
  end

  describe "one batch submission" do
    test "takes precedence over local validation and passes the ordered calls", %{index: index} do
      executors = remote({:pending, "ex_42"})
      assert {:pending, "ex_42"} = run_batch(index, steps(), executors, :continue)
      assert_received {:batch, pairs, :continue}
      assert_pairs(pairs, executors)
      no_dispatch()
    end

    test "invalid results and errors leave valid later receipts intact", %{index: index} do
      for invalid <- invalid_receipts() do
        reply = {:outcomes, "ex", [{3, @failure}, {2, invalid.()}, {1, @success}]}

        assert {:outcomes, "ex", [{1, @success}, {2, :unknown}, {3, @failure}]} =
                 run_batch(index, steps(), remote(reply))

        assert_received {:batch, _, :stop}
        no_dispatch()
      end
    end

    test "raise, throw and exit leave every step uncertain without fallback", %{index: index} do
      for submit <- exceptions() do
        executors = %{"exos" => {Remote, batch_fallback: :local, submit: submit}}

        assert {:outcomes, nil, [{1, :unknown}, {2, :unknown}, {3, :unknown}]} =
                 run_batch(index, steps(), executors)

        assert_received {:batch, _, :stop}
        no_dispatch()
      end
    end
  end

  describe "shared MCP response contract" do
    test "matches the Macus and ExOS examples without resubmission", %{index: index} do
      examples = fixture("batch/execute.json")
      refusal = Error.new(:batch_refused, "Step refused", %{step: 2, kind: :not_permitted})

      for {key, reply} <- [
            {"approval", {:approval_required, examples["approval"]["approval_required"]}},
            {"refusal", {:refused, refusal}},
            {"pending", {:pending, "ex_42"}},
            {"complete", {:outcomes, "ex_42", [{2, @failure}, {1, @success}]}},
            {"interrupted", {:outcomes, "ex_42", [{2, :not_run}, {1, :unknown}]}}
          ] do
        result = handle(index, examples["request"], remote(reply))
        assert result == examples[key]
        assert_received {:batch, _, :stop}
        no_dispatch()
      end

      assert examples["pending"]["pending"]["execution_id"] ==
               examples["complete"]["execution_id"]
    end

    test "closed schemas reject hybrid controls, unexpected payloads and contradictory refusals" do
      examples = fixture("batch/execute.json")
      [ok, failed] = examples["complete"]["steps"]
      [unknown, untouched] = examples["interrupted"]["steps"]

      for invalid <- [
            Map.put(examples["approval"], "steps", [ok]),
            put_in(examples, ["approval", "approval_required", "extra"], true)["approval"],
            Map.put(examples["pending"], "dispatched", false),
            Map.put(examples["pending"], "extra", 0),
            put_in(examples, ["refusal", "error", "dispatched"], true)["refusal"],
            Map.put(examples["complete"], "pending", %{"execution_id" => "ex"}),
            Map.put(examples["complete"], "execution_id", ""),
            Map.put(examples["complete"], "dispatched", false),
            %{"steps" => [untouched], "dispatched" => true}
          ] do
        refute valid?("outputSchema", invalid)
      end

      for invalid <- [
            Map.delete(ok, "result"),
            Map.put(ok, "index", 0),
            Map.put(ok, "extra", true),
            Map.put(failed, "result", %{}),
            Map.put(unknown, "operation_error", %{}),
            Map.delete(unknown, "error"),
            Map.put(untouched, "result", %{})
          ] do
        refute valid?("outputSchema", %{"steps" => [invalid], "dispatched" => true})
      end
    end

    test "invalid controls and lost replies never establish refusal or non-dispatch", %{
      index: index
    } do
      approval = fixture("batch/execute.json")["approval"]["approval_required"]

      for reply <- [
            :lost,
            {:unexpected, "secret"},
            {:pending, ""},
            {:pending, "   "},
            {:pending, String.duplicate("a", 257)},
            {:pending, <<255>>},
            {:approval_required, Map.delete(approval, "step_id")},
            {:approval_required, Map.put(approval, "extra", 1)},
            {:approval_required, %{approval | "plan_digest" => "sha256:bad"}},
            {:approval_required, %{approval | "plan_id" => ""}},
            {:refused, Error.new(:dispatch_failed, "secret")},
            {:refused, Error.new(:batch_refused, "secret", %{kind: :dispatch_failed})},
            {:refused, Error.new(:batch_refused, "secret", %{kind: "invalid_output"})},
            {:refused, Error.new(:batch_refused, "secret", %{step: 4})},
            {:refused, Error.new(:batch_refused, "secret", %{body: "secret"})},
            {:refused, :not_permitted},
            {:outcomes, "", [{1, :not_run}]}
          ] do
        output = handle(index, %{"steps" => steps()}, remote(reply))
        assert output["dispatched"]
        assert Enum.map(output["steps"], & &1["status"]) == ~w(unknown unknown unknown)
        refute Map.has_key?(output, "execution_id")
        refute inspect(output) =~ "secret"
        assert_received {:batch, _, :stop}
        no_dispatch()
      end
    end

    test "preserves independent receipts by index, even after a gap or ambiguity", %{index: index} do
      for {size, entries, statuses} <- [
            {5, [{3, @success}, {1, @success}, {2, @success}], ~w(ok ok ok unknown unknown)},
            {3, [{1, @success}, {1, :not_run}, {3, @failure}, {4, @success}],
             ~w(unknown unknown failed)},
            {3, [{1, :not_run}, {1, :bad, :extra}, {2}, {2, @success}, {3, @failure}],
             ~w(unknown unknown failed)},
            {3, [{2, @success}, {0, @success}, {1, :not_run}, {3, :bad}], ~w(not_run ok unknown)},
            {3, [{1, {:ok, %{}}}, {2, @failure}, {3, :not_run}], ~w(unknown failed not_run)},
            {3, [{1, :not_run}, {2, :not_run}, {3, :not_run}], ~w(not_run not_run not_run)},
            {3, :malformed, ~w(unknown unknown unknown)}
          ] do
        args = %{"steps" => List.duplicate(step(), size)}
        output = handle(index, args, remote({:outcomes, "ex_42", entries}))
        assert output["execution_id"] == "ex_42"
        assert output["dispatched"] == Enum.any?(statuses, &(&1 != "not_run"))
        assert Enum.map(output["steps"], & &1["status"]) == statuses
        assert Enum.map(output["steps"], & &1["index"]) == Enum.to_list(1..size)
        assert_received {:batch, _, _}
        no_dispatch()
      end
    end

    test "local batches omit remote identity", %{index: index} do
      output = handle(index, %{"steps" => steps()}, local())
      refute Map.has_key?(output, "execution_id")
      assert output["dispatched"]
      assert Enum.map(output["steps"], & &1["status"]) == ~w(ok ok ok)
    end
  end

  describe "batch telemetry" do
    test "only counts and a verified source accompany the span", %{index: index} do
      ref =
        attach_local([[:tama_dex, :execute_batch, :start], [:tama_dex, :execute_batch, :stop]])

      request = List.duplicate(step("secret-input"), 4)
      counts = %{steps: 4, ok: 0, failed: 0, unknown: 0, not_run: 0, source: "exos"}
      approval = fixture("batch/execute.json")["approval"]["approval_required"]

      for {executor, expected} <- [
            {remote({:outcomes, "secret", [{1, @success}, {2, @failure}, {4, :not_run}]}),
             %{counts | ok: 1, failed: 1, unknown: 1, not_run: 1}},
            {remote({:pending, "secret"}), counts},
            {remote({:approval_required, approval}), counts},
            {local(fn -> {:error, 3, :not_batchable} end), counts},
            {local(), %{counts | ok: 4}},
            {remote(:lost), %{counts | unknown: 4}}
          ] do
        run_batch(index, request, executor)
        assert_received {[:tama_dex, :execute_batch, :start], ^ref, _, start}
        assert_received {[:tama_dex, :execute_batch, :stop], ^ref, _, stop}
        assert start == %{telemetry_span_context: start.telemetry_span_context, steps: 4}
        assert stop == Map.merge(expected, start)
      end

      run_batch(:no_index, List.duplicate(step(), 100), local())
      assert_received {[:tama_dex, :execute_batch, :stop], ^ref, _, stop}

      assert Map.delete(stop, :telemetry_span_context) == %{
               steps: 32,
               ok: 0,
               failed: 0,
               unknown: 0,
               not_run: 0
             }
    end

    test "even an unexpected index exit emits no exception data" do
      ref = attach_local([[:tama_dex, :execute_batch, :exception]])
      catch_exit(run_batch(:no_index, steps(), local()))
      assert_received {[:tama_dex, :execute_batch, :exception], ^ref, _, metadata}
      assert Map.delete(metadata, :telemetry_span_context) == %{steps: 3}
    end
  end

  test "an unavailable schema cache after local dispatch leaves an uncertain outcome", %{
    index: index
  } do
    executors =
      local(fn -> :ok end, fn _ ->
        :ok = stop_supervised(Index)
        @success
      end)

    assert {:outcomes, nil, [{1, :unknown}, {2, :not_run}, {3, :not_run}]} =
             run_batch(index, steps(), executors, :continue)

    assert_received {:validation, [first | _], :continue}
    assert_received {:execute, ^first}
    no_dispatch()
  end

  test "receipt checks use each original operation's own schema", %{index: index} do
    other = document("exos", ["another"])
    {:ok, _} = TamaDEX.load(index, other, cassette: "second")
    calls = [step(), %{"cassette" => "second", "operation_id" => "another", "input" => %{}}]
    reply = {:outcomes, "ex", [{2, {:ok, %{}}}, {1, {:ok, %{}}}]}

    assert %{
             "steps" => [
               %{"status" => "unknown", "operation_id" => "fixture.read"},
               %{"status" => "ok", "operation_id" => "another", "cassette" => "second"}
             ]
           } = handle(index, %{"steps" => calls}, remote(reply))
  end
end
