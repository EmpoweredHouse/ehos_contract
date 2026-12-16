defmodule EhosContract.GraphRenderer.BusinessShapeTest do
  # What a document's shape means to the business description (#807): which keys may be missing
  # because the engine that wrote it, or the schema it was pruned to, did not know them; and that
  # the hand-made workshop is a document the schema allows.
  use ExUnit.Case, async: true

  alias EhosContract.GraphRenderer.Business.Shape
  alias EhosContract.GraphRenderer.BusinessFixtures, as: Workshop

  @baseline Path.expand("fixtures/business/schema_at_first_bundle.json", __DIR__)

  # Each key graph.v1 gained after its first bundle, by its definition, and where the description
  # prints it: as a late key, unknown in a document where no node of its kind has it.
  @printed %{
    {"contract_document", "description"} => {"contract", :document},
    {"node_command", "description"} => {"contract", "command"},
    {"node_event", "description"} => {"contract", "event"},
    {"node_query", "description"} => {"contract", "query"},
    {"node_domain_process", "description"} => {"domain", "process"},
    {"process_document", "description"} => {"process", :document},
    {"node_process", "description"} => {"process", "process"}
  }

  # The others, which the description does not print: a contract's description as the domain
  # copies it (the contract document's own is read), the descriptions of events in the domain and
  # in a process, and the seed's keys.
  @left_out [
    {"node_contract", "description"},
    {"node_domain_event", "description"},
    {"node_process_event", "description"},
    {"node_actor", "not_seeded"},
    {"node_actor", "seed_records"},
    {"node_domain_actor", "not_seeded"},
    {"node_domain_actor", "seed_records"},
    {"node_command", "seed"},
    {"node_command", "not_seeded_because"},
    {"node_event", "seed_records_because"},
    {"scenario_unit", "rejected_on_value"}
  ]

  # Definitions added after the first bundle: #599's, which `Shape.normalize/1` reads.
  @new_definitions ["node_domain_service_function", "node_domain_service_rule"]

  defp schema,
    do:
      EhosContract.GraphRenderer.schema_path()
      |> File.read!()
      |> JSON.decode!()
      |> Map.fetch!("$defs")

  defp baseline, do: @baseline |> File.read!() |> JSON.decode!() |> Map.fetch!("definitions")

  test "every key added since the first bundle is a late key the description prints, or left out" do
    baseline = baseline()

    added =
      for {definition, %{"properties" => properties}} <- schema(),
          Map.has_key?(baseline, definition),
          key <- Map.keys(properties),
          key not in baseline[definition],
          do: {definition, key}

    assert Enum.sort(added) == Enum.sort(Map.keys(@printed) ++ @left_out)

    late = for {kind, keys} <- Shape.late_keys(), {group, key} <- keys, do: {kind, group, key}
    expected = for {{_definition, key}, {kind, group}} <- @printed, do: {kind, group, key}
    assert Enum.sort(late) == Enum.sort(expected)
  end

  test "every definition added since the first bundle is one the description knows" do
    added =
      for({definition, %{"properties" => _}} <- schema(), do: definition) -- Map.keys(baseline())

    assert added -- @new_definitions == []
  end

  test "the workshop's documents hold every key the schema requires, and no other" do
    schema = schema()

    for document <- Workshop.documents() do
      definition = schema["#{document["kind"]}_document"]
      assert_shape(document, definition, document["kind"])

      for section <- ["nodes", "relations", "scenarios"],
          {group, entries} <- document[section] || %{},
          entry <- entries do
        items = definition["properties"][section]["properties"][group]["items"]
        refute is_nil(items), "#{document["kind"]} has no #{section} group #{group}"
        assert_shape(entry, resolve(schema, items), "#{group} #{entry["id"]}")
      end
    end
  end

  defp resolve(schema, %{"$ref" => "#/$defs/" <> name}), do: schema[name]
  defp resolve(_schema, inline), do: inline

  defp assert_shape(entry, definition, what) do
    keys = Map.keys(entry)
    missing = definition["required"] -- keys
    unknown = keys -- Map.keys(definition["properties"])
    assert missing == [], "#{what} lacks #{inspect(missing)}"
    assert unknown == [], "#{what} has #{inspect(unknown)}, which the schema does not allow"
  end
end
