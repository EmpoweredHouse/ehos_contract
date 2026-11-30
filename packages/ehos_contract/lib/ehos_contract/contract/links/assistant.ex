defmodule EhosContract.Contract.Links.Assistant do
  # E1–E4 (#713): what a contract and its domain open to an assistant
  # (`EhosContract.Assistant`). The callbacks are functions, so only a compiled project
  # can be asked them, and a domain's answer applies to contracts it does not compile
  # with: these rules run between modules, over every contract at once.
  #
  # - **E1.** A domain's `exposure/1` answers `:featured`: only a contract's author
  #   features a capability.
  # - **E2.** A callback answers what it may not, or raises.
  # - **E3.** Guidance that is blank, or longer than an assistant takes.
  # - **E4.** More featured capabilities in the application than an assistant is offered.
  #
  # Each stands at the declaration of the capability it is about.
  @moduledoc false

  alias EhosContract.Assistant
  alias EhosContract.Assistant.Decision
  alias EhosContract.Contract.{Links, Rules}

  @doc false
  @spec check(map()) :: [Links.violation()]
  def check(system) do
    decided =
      for %{domain: domain} = c <- system.contracts, domain != nil do
        {decisions, problems} = Decision.decide(c.model, domain)
        {c, decisions, problems}
      end

    answers =
      for {c, _decisions, problems} <- decided, problem <- problems do
        {message(problem), at(c, problem.capability)}
      end

    answers ++ featured(decided)
  end

  @doc "A problem `EhosContract.Assistant.Decision` found, with its code."
  @spec message(Decision.problem()) :: String.t()
  def message(%{kind: :featured_by_domain, message: message}), do: "E1: " <> message
  def message(%{kind: :answer, message: message}), do: "E2: " <> message
  def message(%{kind: :guidance, message: message}), do: "E3: " <> message

  defp featured(decided) do
    featured =
      for {c, decisions, _problems} <- decided,
          %{exposure: :featured, capability: capability} <- decisions,
          do: {c, capability}

    names = Enum.map(featured, fn {_c, capability} -> capability.capability end)

    for {{c, capability}, index} <- Enum.with_index(featured, 1),
        index > Assistant.max_featured() do
      {"E4: #{capability.capability} of #{inspect(c.module)} is featured capability " <>
         "#{index} of #{length(featured)} " <>
         "(#{Enum.join(names, ", ")}); an application features at most " <>
         "#{Assistant.max_featured()}, and lists the rest", at(c, capability)}
    end
  end

  defp at(contract, capability) do
    declarations =
      case capability.kind do
        :command -> Rules.commands(contract.declarations)
        :query -> contract.declarations.queries
        :record -> for unit <- contract.declarations.units, event <- unit.events, do: event
      end

    case Enum.find(declarations, &(&1.name == capability.name)) do
      nil -> contract.at
      declaration -> Links.at(declaration)
    end
  end
end
