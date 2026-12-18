defmodule EhosContract.GraphRenderer.Business.Set do
  # The documents of one application, checked and keyed: its domain document, and its contract
  # and process documents by their names (#807).
  @moduledoc false

  @schema "ehos_contract.graph.v1"

  defstruct [:domain, contracts: %{}, processes: %{}]

  @type t :: %__MODULE__{
          domain: map(),
          contracts: %{String.t() => map()},
          processes: %{String.t() => map()}
        }

  @doc "The set of `documents`, or an `ArgumentError` that names what is wrong with them."
  @spec new!([map()]) :: t()
  def new!(documents) when is_list(documents) do
    Enum.each(documents, &schema!/1)
    by_kind = Enum.group_by(documents, & &1["kind"])

    domain =
      case Map.get(by_kind, "domain", []) do
        [domain] ->
          domain

        [] ->
          raise ArgumentError, "no domain document among the documents: exactly one is needed"

        [first, second | _] ->
          raise ArgumentError,
                "two domain documents, of #{inspect(first["domain"])} and #{inspect(second["domain"])}: " <>
                  "exactly one is needed"
      end

    %__MODULE__{
      domain: domain,
      contracts: keyed(Map.get(by_kind, "contract", []), "contract", domain),
      processes: keyed(Map.get(by_kind, "process", []), "process", domain)
    }
  end

  def new!(other),
    do: raise(ArgumentError, "expected a list of graph.v1 documents, got: #{inspect(other)}")

  defp schema!(%{"schema" => @schema}), do: :ok

  defp schema!(%{"schema" => schema}),
    do:
      raise(
        ArgumentError,
        "a document of the schema #{inspect(schema)}: this package reads #{@schema} only"
      )

  defp schema!(other),
    do:
      raise(
        ArgumentError,
        "expected a graph.v1 document as a map with a schema, got: #{inspect(other, limit: 5)}"
      )

  defp keyed(documents, kind, domain) do
    Enum.reduce(documents, %{}, fn document, acc ->
      name = document[kind]

      if document["domain"] != domain["domain"] do
        raise ArgumentError,
              "the #{kind} document of #{inspect(name)} belongs to the domain #{inspect(document["domain"])}, " <>
                "not to #{inspect(domain["domain"])}"
      end

      if Map.has_key?(acc, name),
        do: raise(ArgumentError, "two documents of the #{kind} #{inspect(name)}")

      Map.put(acc, name, document)
    end)
  end

  @doc "Whether the domain document names a contract or a process (`kind`) of this `name`."
  @spec named?(map(), String.t(), String.t()) :: boolean()
  def named?(domain, kind, name),
    do: Enum.any?(get_in(domain, ["nodes", kind]) || [], &(&1["name"] == name))
end
