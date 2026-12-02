defmodule EhosContract.Assistant.Decision do
  # What a contract and its domain answer for each capability, combined as
  # `EhosContract.Assistant` says (#713): each callback on its own, the contract's
  # answer where it implements it, else the domain's; a domain never features; a
  # capability confirms when either says so.
  #
  # The compiler reads the problems, and refuses them with their codes
  # (`Links.Assistant.message/1`); the
  # document reads the decisions, of a project that compiled.
  @moduledoc false

  alias EhosContract.Assistant
  alias EhosContract.Assistant.Capability
  alias EhosContract.DslRules
  alias EhosContract.Model

  @typedoc "What one capability is open as, and who opened it."
  @type t :: %{
          capability: Capability.t(),
          exposure: Assistant.exposure(),
          opened_by: :contract | :domain | nil,
          guidance: String.t() | nil,
          confirm: boolean()
        }

  @typedoc "A callback's answer that is refused, with the capability it was about."
  @type problem :: %{
          capability: Capability.t(),
          kind: :featured_by_domain | :answer | :guidance,
          message: String.t()
        }

  @doc """
  The decision for each capability of the contract `model`, whose domain's model is
  `domain`, in the order the contract declares them, with every problem found.
  """
  @spec decide(map(), map()) :: {[t()], [problem()]}
  def decide(model, domain) do
    contract = implementer(model.module)
    default = implementer(domain.module)

    model
    |> capabilities(domain)
    |> Enum.map(&decide(&1, contract, default))
    |> Enum.unzip()
    |> then(fn {decisions, problems} -> {decisions, List.flatten(problems)} end)
  end

  # Commands, queries, then recorded events, each in declaration order: a granted
  # capability's name is `<domain>.<name>`, which `Model.capabilities/1` keys them by.
  defp capabilities(model, domain) do
    granted = Model.capabilities(model)

    declared =
      Enum.map(model.commands, &{:command, &1.name}) ++
        Enum.map(model.queries, &{:query, &1.name}) ++
        for(e <- model.events, e.recorded_by != [], do: {:record, e.name})

    for {kind, name} <- declared,
        capability = "#{domain.name}.#{name}",
        match?(%{kind: ^kind}, granted[capability]) do
      %Capability{contract: model.id, kind: kind, name: name, capability: capability}
    end
  end

  defp decide(capability, contract, default) do
    {exposure, opened_by, exposure_problems} = exposure(capability, contract, default)
    {guidance, guidance_problems} = guidance(capability, contract, default)
    {confirm, confirm_problems} = confirm(capability, contract, default)

    decision = %{
      capability: capability,
      exposure: exposure,
      opened_by: if(exposure == :hidden, do: nil, else: opened_by),
      guidance: guidance,
      confirm: confirm
    }

    {decision, exposure_problems ++ guidance_problems ++ confirm_problems}
  end

  defp exposure(capability, contract, default) do
    cond do
      implements?(contract, :exposure) ->
        contract_exposure(capability, contract, ask(contract, :exposure, capability))

      implements?(default, :exposure) ->
        domain_exposure(capability, default, ask(default, :exposure, capability))

      true ->
        {:hidden, nil, []}
    end
  end

  defp contract_exposure(_capability, _contract, {:ok, answer})
       when answer in [:hidden, :listed, :featured],
       do: {answer, :contract, []}

  defp contract_exposure(capability, contract, other),
    do: {:hidden, nil, [invalid(capability, contract, :exposure, other)]}

  defp domain_exposure(_capability, _default, {:ok, answer}) when answer in [:hidden, :listed],
    do: {answer, :domain, []}

  defp domain_exposure(capability, default, {:ok, :featured}) do
    {:hidden, nil,
     [
       problem(
         capability,
         :featured_by_domain,
         "the domain #{inspect(default)} answers :featured from exposure/1 for " <>
           "#{describe(capability)}; a domain lists or hides, and only the contract " <>
           "features a capability"
       )
     ]}
  end

  defp domain_exposure(capability, default, other),
    do: {:hidden, nil, [invalid(capability, default, :exposure, other)]}

  defp guidance(capability, contract, default) do
    case Enum.find([contract, default], &implements?(&1, :guidance)) do
      nil -> {nil, []}
      module -> guidance_answer(capability, module, ask(module, :guidance, capability))
    end
  end

  defp guidance_answer(_capability, _module, {:ok, nil}), do: {nil, []}

  defp guidance_answer(capability, module, {:ok, text} = answer) when is_binary(text) do
    cond do
      not String.valid?(text) ->
        {nil, [invalid(capability, module, :guidance, answer)]}

      String.trim(text) == "" ->
        {nil,
         [
           problem(
             capability,
             :guidance,
             "#{inspect(module)} answers blank guidance for #{describe(capability)}; " <>
               "answer nil for none"
           )
         ]}

      DslRules.code_points(text) > Assistant.max_guidance() ->
        {nil,
         [
           problem(
             capability,
             :guidance,
             "#{inspect(module)} answers guidance of #{DslRules.code_points(text)} characters for " <>
               "#{describe(capability)}; an assistant takes at most " <>
               "#{Assistant.max_guidance()}"
           )
         ]}

      true ->
        {text, []}
    end
  end

  defp guidance_answer(capability, module, other),
    do: {nil, [invalid(capability, module, :guidance, other)]}

  # A query is never confirmed, so neither is asked about one.
  defp confirm(%Capability{kind: :query}, _contract, _default), do: {false, []}

  defp confirm(capability, contract, default) do
    answers =
      for module <- [contract, default],
          implements?(module, :confirm?),
          do: confirm_answer(capability, module, ask(module, :confirm?, capability))

    {Enum.any?(answers, &(&1 == true)), for({:problem, problem} <- answers, do: problem)}
  end

  defp confirm_answer(_capability, _module, {:ok, answer}) when is_boolean(answer), do: answer

  defp confirm_answer(capability, module, other),
    do: {:problem, invalid(capability, module, :confirm?, other)}

  defp ask(module, callback, capability) do
    {:ok, apply(module, callback, [capability])}
  rescue
    error -> {:raised, error}
  catch
    kind, reason -> {:raised, {kind, reason}}
  end

  defp invalid(capability, module, callback, {:raised, error}) do
    problem(
      capability,
      :answer,
      "#{inspect(module)}.#{callback}/1 raises for #{describe(capability)}: " <>
        raised(error) <> "; a callback answers for every capability it is asked about"
    )
  end

  defp invalid(capability, module, callback, {:ok, answer}) do
    problem(
      capability,
      :answer,
      "#{inspect(module)}.#{callback}/1 answers #{inspect(answer, limit: 5, printable_limit: 60)} " <>
        "for #{describe(capability)}; it answers #{expected(callback)}"
    )
  end

  defp raised(%{__exception__: true} = error), do: Exception.message(error)
  defp raised({kind, reason}), do: "#{kind} #{inspect(reason, limit: 5)}"

  defp expected(:exposure), do: ":hidden, :listed or :featured"
  defp expected(:guidance), do: "a string of text or nil"
  defp expected(:confirm?), do: "true or false"

  defp problem(capability, kind, message),
    do: %{capability: capability, kind: kind, message: message}

  defp describe(%Capability{kind: :record, name: name}), do: "recorded event #{inspect(name)}"
  defp describe(%Capability{kind: kind, name: name}), do: "#{kind} #{inspect(name)}"

  @doc """
  Whether `module` declares `@behaviour EhosContract.Assistant`: the one test of what is asked,
  which the document, the compiler and `mix ehos_contract.check` share. A function of the same
  name in a module that does not declare it does not count, and neither does a module that is not
  compiled.
  """
  @spec declares?(term()) :: boolean()
  def declares?(module) do
    is_atom(module) and Code.ensure_loaded?(module) and
      Assistant in (module.module_info(:attributes)
                    |> Keyword.get_values(:behaviour)
                    |> List.flatten())
  end

  # A module that declares the behaviour, or `nil`.
  defp implementer(module), do: if(declares?(module), do: module)

  defp implements?(nil, _callback), do: false

  defp implements?(module, callback), do: function_exported?(module, callback, 1)
end
