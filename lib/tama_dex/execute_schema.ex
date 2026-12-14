defmodule TamaDEX.ExecuteSchema do
  @moduledoc false

  alias TamaDEX.Profile

  @limit 32
  @id_limit 256

  @operation_id_schema Map.put(
                         Profile.dotted_operation_id_schema(),
                         "description",
                         "The literal operation ID, copied from a search result."
                       )

  @single %{
    "type" => "object",
    "required" => ["cassette", "operation_id", "input"],
    "properties" => %{
      "cassette" => %{
        "type" => "string",
        "pattern" => "^[a-z][a-z0-9_]{0,63}$",
        "description" => "The cassette, copied from a search result."
      },
      "operation_id" => @operation_id_schema,
      "input" => %{
        "type" => "object",
        "description" =>
          "The operation's input, matching the input_schema of its search result, " <>
            "including any confirmation field."
      }
    },
    "additionalProperties" => false
  }

  def limit, do: @limit
  def id_limit, do: @id_limit
  def single, do: @single

  # Leave maxItems off the input so a host can relay batch_too_large.
  defp steps, do: %{"type" => "array", "minItems" => 1, "items" => @single}

  def batch do
    closed(
      %{
        "steps" => steps(),
        "on_error" => %{"enum" => ["stop", "continue"], "default" => "stop"}
      },
      ["steps"]
    )
  end

  def responses(fields) do
    id = %{
      "type" => "string",
      "minLength" => 1,
      "maxLength" => @id_limit,
      "pattern" => "\\S"
    }

    approval =
      closed(%{
        "execution_id" => id,
        "plan_id" => id,
        "step_id" => id,
        "plan_digest" => %{
          "type" => "string",
          "pattern" => "^sha256:[0-9a-f]{64}$",
          "maxLength" => 71
        }
      })

    [
      closed(%{"approval_required" => approval, "dispatched" => %{"const" => false}}),
      closed(%{"pending" => closed(%{"execution_id" => id}), "dispatched" => %{"const" => true}}),
      outcomes(fields, id)
    ]
  end

  defp outcomes(fields, id) do
    steps = %{
      "type" => "array",
      "minItems" => 1,
      "maxItems" => @limit,
      "items" => step_output(fields)
    }

    # A batch is undispatched exactly when every step is proven not_run.
    ran = %{"properties" => %{"status" => %{"enum" => ["ok", "failed", "unknown"]}}}

    closed(
      %{"steps" => steps, "execution_id" => id, "dispatched" => %{"type" => "boolean"}},
      ["steps", "dispatched"]
    )
    |> Map.merge(%{
      "if" => %{"properties" => %{"steps" => %{"contains" => ran}}},
      "then" => %{"properties" => %{"dispatched" => %{"const" => true}}},
      "else" => %{"properties" => %{"dispatched" => %{"const" => false}}}
    })
  end

  defp unknown_error do
    common = %{
      "message" => %{"type" => "string", "maxLength" => 256},
      "dispatched" => %{"const" => true}
    }

    identity = %{
      "type" => "object",
      "minProperties" => 1,
      "maxProperties" => 8,
      "additionalProperties" => %{
        "type" => ["string", "integer", "boolean"],
        "maxLength" => 256
      }
    }

    %{
      "oneOf" => [
        closed(Map.put(common, "kind", %{"const" => "dispatch_failed"})),
        closed(
          Map.merge(common, %{
            "kind" => %{"const" => "invalid_output"},
            "details" => closed(%{"identity" => identity})
          })
        )
      ]
    }
  end

  defp step_output(fields) do
    variants = [
      {"ok", %{"result" => %{"type" => "object"}}},
      {"failed", %{"operation_error" => %{"type" => "object"}}},
      {"unknown", %{"error" => unknown_error()}},
      {"not_run", %{}}
    ]

    branches =
      for {status, payload} <- variants do
        fields
        |> Map.merge(payload)
        |> Map.put("status", %{"const" => status})
        |> Map.put("index", %{"type" => "integer", "minimum" => 1, "maximum" => @limit})
        |> closed()
      end

    %{"oneOf" => branches}
  end

  defp closed(properties), do: closed(properties, properties |> Map.keys() |> Enum.sort())

  defp closed(properties, required) do
    %{
      "type" => "object",
      "properties" => properties,
      "required" => required,
      "additionalProperties" => false
    }
  end
end
