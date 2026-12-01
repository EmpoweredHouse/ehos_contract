defmodule EhosContractHost.AssistantDocumentTest do
  @moduledoc """
  #713: what the case studies open to an AI assistant, as `mix ehos_contract.assistant`
  writes it. `Billing` lists two commands, one of which asks for confirmation; every
  other capability of the sandbox stays hidden, and the document holds to its schema.
  """

  use ExUnit.Case, async: true

  alias EhosContract.Assistant.Document

  defp document,
    do: Document.build(EhosContract.Registry.contracts(), EhosContract.Registry.processes())

  test "Billing lists record_usage, and cancel_subscription with confirmation, and nothing else" do
    opened =
      for c <- document()["capabilities"],
          do: Map.take(c, ~w(capability exposure opened_by confirm))

    assert opened == [
             %{
               "capability" => "billing.record_usage",
               "exposure" => "listed",
               "opened_by" => "contract",
               "confirm" => false
             },
             %{
               "capability" => "billing.cancel_subscription",
               "exposure" => "listed",
               "opened_by" => "contract",
               "confirm" => true
             }
           ]
  end

  test "the document holds to its JSON Schema" do
    schema = Document.schema_path() |> File.read!() |> Jason.decode!() |> JSV.build!()
    decoded = document() |> Document.encode() |> Jason.decode!()

    case JSV.validate(decoded, schema) do
      {:ok, _valid} -> :ok
      {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
    end
  end
end
