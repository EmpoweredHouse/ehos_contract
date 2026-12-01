defmodule EhosContract.Contract.Rules.Descriptions do
  # E5 (#715): a `description:` longer than an assistant takes. The assistant document
  # carries the description of every command, query and recorded event it opens, and of
  # every contract and process module, so each one reaches every conversation an
  # assistant has with the application; guidance has its bound (E3), and a description
  # has its own, `EhosContract.Assistant.max_description/0`.
  #
  # Counted in code points, as JSON Schema's `maxLength` counts them, so the compiler and
  # the schema of `ehos.assistant/v1` refuse the same text. Every description is held to
  # it, opened to an assistant or not: whether it is opened is a callback's answer, known
  # only once the project compiles, and a description is written once for every reader.
  @moduledoc false

  alias EhosContract.Assistant
  alias EhosContract.Contract.Rules
  alias EhosContract.DslRules

  @doc false
  @spec check(map()) :: [DslRules.violation()]
  def check(declarations) do
    described =
      Rules.commands(declarations) ++ declarations.queries ++ Rules.local_events(declarations)

    for declaration <- described,
        problem <- too_long(declaration.description) do
      {"E5: #{kind(declaration)} #{inspect(declaration.name)} has a description of " <>
         problem, declaration}
    end
  end

  @doc false
  # The `description:` of a contract's or a process module's `use`, written at `at`.
  @spec of_use(String.t() | nil, term(), String.t()) :: [DslRules.violation()]
  def of_use(description, at, what) do
    for problem <- too_long(description),
        do: {"E5: the #{what} has a description of " <> problem, at}
  end

  defp too_long(description) when is_binary(description) do
    length = DslRules.code_points(description)

    if length > Assistant.max_description(),
      do: [
        "#{length} code points; an assistant takes at most #{Assistant.max_description()}: " <>
          "say what it is for in a few sentences"
      ],
      else: []
  end

  defp too_long(_none), do: []

  defp kind(%EhosContract.Contract.Dsl.Command{}), do: "command"
  defp kind(%EhosContract.Contract.Dsl.Query{}), do: "query"
  defp kind(%EhosContract.Contract.Dsl.Event{}), do: "event"
end
