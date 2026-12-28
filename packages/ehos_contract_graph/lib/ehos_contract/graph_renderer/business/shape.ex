defmodule EhosContract.GraphRenderer.Business.Shape do
  # What a document's shape says, so that a shape is never read as business (#807).
  #
  # An engine writes every group it knows, even an empty one, so a group missing from a
  # document is one the engine that wrote it, or the schema it was pruned to, did not know: it
  # is unknown there, not empty. A key `graph.v1` gained after the first bundle is unknown in
  # a set where no node of its kind has it, as one engine writes all documents of a set. Every
  # other key is known: its absence means none, or false, since the engine writes no nil and no
  # false.
  @moduledoc false

  alias EhosContract.GraphRenderer.Business.Set

  # The keys added to `graph.v1` after the first bundle that the description prints, by the
  # kind of document and the group of nodes they are on (`:document` for the document's own
  # key). `test/business_shape_test.exs` holds every key added since then to this list or to
  # the keys it leaves out.
  @late_keys %{
    "domain" => [{"process", "description"}],
    "contract" => [
      {:document, "description"},
      {"command", "description"},
      {"event", "description"},
      {"query", "description"}
    ],
    "process" => [{:document, "description"}, {"process", "description"}]
  }

  @doc "The late keys the description prints, by the kind of document."
  @spec late_keys() :: %{String.t() => [{:document | String.t(), String.t()}]}
  def late_keys, do: @late_keys

  @doc """
  The set with each domain service in one shape: its functions nested in it, as every engine
  before #599 writes them. A service whose functions are nodes of their own is nested; one whose
  `functions` is empty in a document without those nodes' group, because a schema that does not
  know them pruned it, is marked `"functions_unknown"`.
  """
  @spec normalize(Set.t()) :: Set.t()
  def normalize(%Set{} = set),
    do: %{set | contracts: Map.new(set.contracts, fn {name, doc} -> {name, nest(doc)} end)}

  defp nest(%{"nodes" => %{"domain_service" => services} = nodes} = doc) do
    split? = Map.has_key?(nodes, "domain_service_function")
    functions = nodes["domain_service_function"] || []
    rules = nodes["domain_service_rule"] || []

    services =
      for service <- services do
        case service["functions"] do
          [_ | _] ->
            service

          _none when split? ->
            nested =
              for function <- functions, function["of"] == service["id"] do
                Map.put(
                  function,
                  "rules",
                  for(rule <- rules, rule["of"] == function["id"], do: rule)
                )
              end

            Map.put(service, "functions", nested)

          _none ->
            Map.put(service, "functions_unknown", true)
        end
      end

    nodes =
      nodes
      |> Map.put("domain_service", services)
      |> Map.drop(["domain_service_function", "domain_service_rule"])

    %{doc | "nodes" => nodes}
  end

  defp nest(doc), do: doc

  @doc """
  Both sets cut to what both know, so that comparing them finds business alone: the late keys
  both have; for each document in both, the groups both have; a document one set's domain names
  but does not hold is taken from the other set; a service unknown on one side is unknown on
  both.
  """
  @spec common(Set.t(), Set.t()) :: {Set.t(), Set.t()}
  def common(%Set{} = before, %Set{} = after_set) do
    {before, after_set} = cut_late_keys(before, after_set)
    {domain_before, domain_after} = pair(before.domain, after_set.domain)
    {contracts_before, contracts_after} = pairs(before, after_set, :contracts, "contract")
    {processes_before, processes_after} = pairs(before, after_set, :processes, "process")

    {%Set{domain: domain_before, contracts: contracts_before, processes: processes_before},
     %Set{domain: domain_after, contracts: contracts_after, processes: processes_after}}
  end

  # By the whole set: what is described can go to a contract in which nothing was.
  defp cut_late_keys(before, after_set) do
    for {kind, keys} <- @late_keys,
        late <- keys,
        not Enum.all?([before, after_set], &knows?(&1, kind, late)),
        reduce: {before, after_set} do
      {left, right} -> {strip(left, kind, late), strip(right, kind, late)}
    end
  end

  defp knows?(set, kind, late), do: Enum.any?(documents(set, kind), &known?(&1, late))

  defp documents(set, "domain"), do: [set.domain]
  defp documents(set, "contract"), do: Map.values(set.contracts)
  defp documents(set, "process"), do: Map.values(set.processes)

  defp strip(set, "domain", late), do: %{set | domain: strip(set.domain, late)}
  defp strip(set, "contract", late), do: %{set | contracts: strip_each(set.contracts, late)}
  defp strip(set, "process", late), do: %{set | processes: strip_each(set.processes, late)}

  defp strip_each(documents, late),
    do: Map.new(documents, fn {name, doc} -> {name, strip(doc, late)} end)

  defp pairs(before, after_set, field, kind) do
    left = Map.fetch!(before, field)
    right = Map.fetch!(after_set, field)

    Enum.reduce(Enum.sort(Enum.uniq(Map.keys(left) ++ Map.keys(right))), {%{}, %{}}, fn name,
                                                                                        {l, r} ->
      case {left[name], right[name]} do
        {nil, doc} ->
          if Set.named?(before.domain, kind, name), do: {l, r}, else: {l, Map.put(r, name, doc)}

        {doc, nil} ->
          if Set.named?(after_set.domain, kind, name),
            do: {l, r},
            else: {Map.put(l, name, doc), r}

        {doc_l, doc_r} ->
          {doc_l, doc_r} = pair(doc_l, doc_r)
          {Map.put(l, name, doc_l), Map.put(r, name, doc_r)}
      end
    end)
  end

  defp pair(left, right) do
    {left, right} = {groups(left, right), groups(right, left)}
    unknown = MapSet.union(unknown_services(left), unknown_services(right))
    {mark_unknown(left, unknown), mark_unknown(right, unknown)}
  end

  # `doc` with only the groups `other` has too.
  defp groups(doc, other) do
    Enum.reduce(["nodes", "relations", "scenarios"], doc, fn section, doc ->
      case {doc[section], other[section]} do
        {%{} = mine, %{} = theirs} -> Map.put(doc, section, Map.take(mine, Map.keys(theirs)))
        _otherwise -> doc
      end
    end)
  end

  defp known?(doc, {:document, key}), do: Map.has_key?(doc, key)

  defp known?(doc, {group, key}),
    do: Enum.any?(get_in(doc, ["nodes", group]) || [], &Map.has_key?(&1, key))

  defp strip(doc, {:document, key}), do: Map.delete(doc, key)

  defp strip(doc, {group, key}) do
    case get_in(doc, ["nodes", group]) do
      nil -> doc
      nodes -> put_in(doc, ["nodes", group], Enum.map(nodes, &Map.delete(&1, key)))
    end
  end

  defp unknown_services(doc),
    do:
      MapSet.new(
        for(
          s <- get_in(doc, ["nodes", "domain_service"]) || [],
          s["functions_unknown"],
          do: s["id"]
        )
      )

  defp mark_unknown(doc, unknown) do
    case get_in(doc, ["nodes", "domain_service"]) do
      nil ->
        doc

      services ->
        put_in(
          doc,
          ["nodes", "domain_service"],
          Enum.map(
            services,
            &if(&1["id"] in unknown, do: Map.put(&1, "functions_unknown", true), else: &1)
          )
        )
    end
  end
end
