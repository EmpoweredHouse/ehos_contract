defmodule EhosContract.GraphRenderer.Business.Set do
  # The documents of one application, checked and keyed: its domain document, and its contract
  # and process documents by their names (#807). Each text of them is on one line here, because
  # one line is one statement: a label that holds a line break must not become a second rule, or
  # a heading. A text that was only wrapped anew is then no change either. A description that
  # starts with a mark of Markdown still reads as what the mark says: nothing is escaped.
  @moduledoc false

  @schema "ehos_contract.graph.v1"
  # The last three are separators that some readers of text split lines at, Python's among them.
  @line_breaks ["\n", "\r", "\v", "\f", "\u0085", "\u2028", "\u2029", "\x1C", "\x1D", "\x1E"]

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
    documents = one_line(documents)
    Enum.each(documents, &ids!/1)
    by_kind = Enum.group_by(documents, & &1["kind"])

    domain =
      case Map.get(by_kind, "domain", []) do
        [domain] ->
          domain

        [] ->
          raise ArgumentError, "no domain document among the documents: exactly one is needed"

        [first, second | _] ->
          raise ArgumentError,
                "two domain documents, of #{shown(first["domain"])} and #{shown(second["domain"])}: " <>
                  "exactly one is needed"
      end

    %__MODULE__{
      domain: domain,
      contracts: keyed(Map.get(by_kind, "contract", []), "contract", domain),
      processes: keyed(Map.get(by_kind, "process", []), "process", domain)
    }
  end

  def new!(other),
    do: raise(ArgumentError, "expected a list of graph.v1 documents, got: #{shown(other)}")

  @doc """
  A value as a message names it: an atom or a small number as it is, the start of a text, and of
  any other only its kind. A message goes to a log, and a document holds what an application says of itself.
  """
  @spec shown(term()) :: String.t()
  def shown(value) when is_binary(value), do: inspect(value, printable_limit: 80)
  def shown(value) when is_atom(value) or is_float(value), do: inspect(value)
  def shown(value) when value in -1_000_000_000..1_000_000_000, do: inspect(value)
  def shown(value) when is_integer(value), do: "a long number"
  def shown(value) when is_map(value), do: "a map"
  def shown(value) when is_list(value), do: "a list"
  def shown(_value), do: "another kind of value"

  defp one_line(text) when is_binary(text) do
    if String.contains?(text, @line_breaks) do
      text
      |> String.split(@line_breaks)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.join(" ")
    else
      text
    end
  end

  defp one_line(list) when is_list(list), do: Enum.map(list, &one_line/1)
  # What a host's JSON decoder made of a number or a date: it has no text of the contract.
  defp one_line(%_{} = struct), do: struct
  defp one_line(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, one_line(v)} end)
  defp one_line(value), do: value

  defp schema!(%{"schema" => @schema}), do: :ok

  defp schema!(%{"schema" => schema}),
    do:
      raise(
        ArgumentError,
        "a document of the schema #{shown(schema)}: this package reads #{@schema} only"
      )

  defp schema!(other),
    do:
      raise(
        ArgumentError,
        "expected a graph.v1 document as a map with a schema, got: #{shown(other)}"
      )

  # A change is found by the ids of nodes and relations, so a second one of an id could hide it.
  defp ids!(document) do
    ids =
      for part <- ["nodes", "relations"],
          {_kind, [_ | _] = list} <- document[part] || %{},
          %{"id" => id} <- list,
          do: id

    case ids -- Enum.uniq(ids) do
      [] ->
        :ok

      [id | _] ->
        raise ArgumentError, "two nodes or relations of a document have the id #{shown(id)}"
    end
  end

  defp keyed(documents, kind, domain) do
    Enum.reduce(documents, %{}, fn document, acc ->
      name = document[kind]

      if document["domain"] != domain["domain"] do
        raise ArgumentError,
              "the #{kind} document of #{shown(name)} belongs to the domain #{shown(document["domain"])}, " <>
                "not to #{shown(domain["domain"])}"
      end

      if Map.has_key?(acc, name),
        do: raise(ArgumentError, "two documents of the #{kind} #{shown(name)}")

      Map.put(acc, name, document)
    end)
  end

  @doc "Whether the domain document names a contract or a process (`kind`) of this `name`."
  @spec named?(map(), String.t(), String.t()) :: boolean()
  def named?(domain, kind, name),
    do: Enum.any?(get_in(domain, ["nodes", kind]) || [], &(&1["name"] == name))
end
