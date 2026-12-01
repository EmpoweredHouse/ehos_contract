defmodule EhosContract.Assistant.Document do
  @moduledoc """
  The assistant document, `ehos.assistant/v1`: what an application opens to an AI
  assistant, as its contracts and domains decide it (`EhosContract.Assistant`), for the
  platform to take with a deployment. `mix ehos_contract.assistant` writes it.

      %{
        "schema" => "ehos.assistant/v1",
        "capabilities" => [
          %{
            "capability" => "lending.lend_book",
            "contract" => "lending.circulation",
            "kind" => "command",
            "name" => "lend_book",
            "label" => "Lend a book",
            "description" => nil,
            "guidance" => "Ask for the reader's card number; never guess it from a name.",
            "exposure" => "listed",
            "opened_by" => "contract",
            "confirm" => true,
            "creates" => true,
            "input" => %{"type" => "object", ...}
          }
        ],
        "contracts" => [
          %{"id" => "lending.circulation", "context" => "circulation",
            "context_label" => "Circulation", "description" => nil}
        ],
        "processes" => [
          %{"id" => "lending.loan", "label" => "A loan", "description" => nil}
        ]
      }

  **Capabilities.** Each command, query and recorded event a person may use and an
  assistant may see: not hidden. Its `kind` is `"command"`, `"query"` or `"record"`; its
  `exposure` `"listed"` or `"featured"`; `opened_by` says whether the contract or its
  domain decided the exposure. `input` is the JSON Schema (2020-12) of what a call
  sends, the fields a request carries as `EhosContract.call/3` reads them, without an
  identity the library generates or a field the host supplies. A query has `output`,
  its answer, `{"rows": [...]}` or `{"row": ...}`; a command has `creates`, whether it
  creates its unit, which then needs an idempotency key. A query never confirms.

  **Contracts and processes.** Every contract and process module of the application,
  with its description for its process owner (`description:` in its `use`), `nil` where
  it has none: what an assistant explains a process from.

  Capabilities are in the order of their contracts' ids, then commands, queries and
  recorded events in declaration order; contracts and processes by id. Every object's
  keys are sorted when encoded (`encode/2`), so two documents compare with `diff`.

  The document is built from a project that compiled: the `:ehos_contract` compiler
  has refused every answer `build/2` could not use. Its JSON Schema is
  `schema_path/0`.
  """

  alias EhosContract.Assistant.Decision
  alias EhosContract.{JsonSchema, Model}
  alias EhosContract.Contract.Links

  @version "ehos.assistant/v1"

  @doc "The format this module writes, `\"ehos.assistant/v1\"`."
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  The document of `contracts` and `processes`, modules or models, as
  `EhosContract.Registry.contracts/0` and `processes/0` return them.

  Raises `ArgumentError` when a contract's domain is not compiled, or when a callback
  answers what the `:ehos_contract` compiler refuses, naming each such answer.
  """
  @spec build([module() | map()], [module() | map()]) :: map()
  def build(contracts, processes) do
    # A module reached twice, as an application listed twice brings it, is one contract.
    models =
      contracts |> Enum.map(&Model.fetch/1) |> Enum.uniq_by(& &1.module) |> Enum.sort_by(& &1.id)

    capabilities =
      Enum.flat_map(models, fn model ->
        domain = Model.fetch(model.domain)

        case Decision.decide(model, domain) do
          {decisions, []} ->
            for d <- decisions, d.exposure != :hidden, do: capability(model, domain, d)

          {_decisions, problems} ->
            raise ArgumentError,
                  "#{inspect(model.module)} cannot be opened to an assistant:\n" <>
                    Enum.map_join(problems, "\n", &"  #{Links.Assistant.message(&1)}")
        end
      end)

    twice =
      for {name, [_, _ | _] = declared} <-
            Enum.group_by(models_capabilities(models), &elem(&1, 0), &elem(&1, 1)),
          do: {name, declared}

    twice = Enum.sort(twice)

    # The compiler holds a capability's name unique among the contracts it compiles; the
    # configured applications can bring contracts it never saw together.
    if twice != [],
      do:
        raise(
          ArgumentError,
          Enum.map_join(twice, "\n", fn {name, modules} ->
            "D14: the capability #{name} is declared by " <>
              names(modules) <>
              "; " <>
              "the platform grants a capability by its name, so it is declared once"
          end)
        )

    featured = for %{"exposure" => "featured"} = c <- capabilities, do: c["capability"]

    if length(featured) > EhosContract.Assistant.max_featured(),
      do:
        raise(
          ArgumentError,
          "E4: #{length(featured)} capabilities are featured (#{Enum.join(featured, ", ")}); " <>
            "an application features at most #{EhosContract.Assistant.max_featured()}, and " <>
            "lists the rest"
        )

    %{
      "schema" => @version,
      "capabilities" => capabilities,
      "contracts" => Enum.map(models, &contract/1),
      "processes" =>
        processes
        |> Enum.map(&Model.fetch/1)
        |> Enum.uniq_by(& &1.module)
        |> Enum.sort_by(& &1.id)
        |> Enum.map(&process/1)
    }
  end

  defp names(modules) do
    {last, rest} = modules |> Enum.map(&inspect/1) |> List.pop_at(-1)
    if rest == [], do: last, else: Enum.join(rest, ", ") <> " and " <> last
  end

  # Every capability a person may use, open or not, with the contract module that declares it.
  defp models_capabilities(models) do
    for model <- models,
        {name, %{kind: kind}} <- Model.capabilities(model),
        kind != :subscribe,
        do: {name, model.module}
  end

  @doc """
  The document as JSON, every object's keys sorted, so the same declarations give the
  same bytes. `pretty: true` indents it.
  """
  @spec encode(map(), keyword()) :: String.t()
  def encode(document, opts \\ []),
    do: document |> ordered() |> Jason.encode!(pretty: Keyword.get(opts, :pretty, false))

  @doc "Where the JSON Schema of an `ehos.assistant/v1` document is: in the package's `priv/schema`."
  @spec schema_path() :: Path.t()
  def schema_path, do: Application.app_dir(:ehos_contract, "priv/schema/assistant.v1.json")

  defp capability(model, domain, decision) do
    %{capability: c} = decision
    declaration = declaration(model, c)

    %{
      "capability" => c.capability,
      "contract" => c.contract,
      "kind" => Atom.to_string(c.kind),
      "name" => Atom.to_string(c.name),
      "label" => declaration.label,
      "description" => written(Map.get(declaration, :description)),
      "guidance" => decision.guidance,
      "exposure" => Atom.to_string(decision.exposure),
      "opened_by" => Atom.to_string(decision.opened_by),
      "confirm" => decision.confirm,
      "input" => input(model, domain, c.kind, declaration)
    }
    |> with_kind(model, domain, c.kind, declaration)
  end

  defp with_kind(document, model, domain, :query, query) do
    read_model = Enum.find(model.read_models, &(&1.name == query.reads))
    Map.put(document, "output", EhosContract.OpenAPI.query_answer(query, read_model, domain))
  end

  defp with_kind(document, _model, _domain, :command, command),
    do: Map.put(document, "creates", Map.get(command, :creates, false))

  defp with_kind(document, _model, _domain, :record, _event), do: document

  defp declaration(model, %{kind: :command, name: name}),
    do: Enum.find(model.commands, &(&1.name == name))

  defp declaration(model, %{kind: :query, name: name}),
    do: Enum.find(model.queries, &(&1.name == name))

  defp declaration(model, %{kind: :record, name: name}),
    do: Enum.find(model.events, &(&1.name == name))

  defp input(_model, domain, :query, query), do: JsonSchema.object(query.params, domain)

  # What a request sends, as `EhosContract.Form` reads it: not a field the host supplies,
  # nor the identity the library generates for a command that creates.
  defp input(model, domain, _kind, declaration) do
    excluded = EhosContract.Form.excluded(model, declaration)
    declaration.fields |> Enum.reject(&(&1.name in excluded)) |> JsonSchema.object(domain)
  end

  defp contract(model) do
    domain = Model.fetch(model.domain)
    context = Enum.find(domain.contexts, &(&1.name == model.context))

    %{
      "id" => model.id,
      "context" => Atom.to_string(model.context),
      "context_label" => context && context.label,
      "description" => written(Map.get(model, :description))
    }
  end

  defp process(model) do
    %{
      "id" => model.id,
      "label" => model.label,
      "description" => written(Map.get(model, :description))
    }
  end

  # A blank description is none.
  defp written(nil), do: nil
  defp written(text), do: if(String.trim(text) == "", do: nil, else: text)

  defp ordered(%{} = map) do
    map
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {key, value} -> {key, ordered(value)} end)
    |> Jason.OrderedObject.new()
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(value), do: value
end
