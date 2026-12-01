defmodule EhosContract.Check do
  # **Static** checks: the contract against the binary, without a single query
  # against the log.
  #
  # The product plan separates the two halves of verification, and that separation
  # has a consequence for the code: this half belongs to CI, is cheap and immediate,
  # and **needs no interface**. The other half, the behavioural one, lives in
  # `EhosContract.Conformance` and reads the log.
  #
  # The logic lives here rather than in the mix task, where it would be a private
  # function — that is, **logic with no test**. A check nobody checks quietly stops
  # working.
  @moduledoc false

  alias EhosContract.Assistant.Decision
  alias EhosContract.Check.Finding
  alias EhosContract.Contract.Links
  alias EhosContract.Model

  @doc """
  What `mix ehos_contract.check` says about contracts (plan E7c-2), each finding
  at the declaration it is about (plan EL1).

  Much of what a whole-program check could look for a contract cannot compile
  without — a name declared twice, a rule function that does not exist are L2 and L3
  rules of the DSL. What is left here is whether the contract is implemented — not
  at all is legal and noted (D3), in part is a command or a consumer dispatch will
  refuse, and a warning.
  """
  @spec findings([module()] | nil) :: [Finding.t()]
  def findings(contracts \\ nil) do
    for contract <- contracts || EhosContract.Registry.contracts(),
        %{} = linked <- [Links.contract(contract)],
        finding <- implemented_findings(linked) do
      finding
    end
  end

  @doc """
  What `mix ehos_contract.check` says about process modules, `use EhosContract.Process`
  (plan DD, P2d, #213), at the module's `use` and its promises: a process with no
  `accountable`, a `deadline` or a promise the process owner has not confirmed, a
  promise with no `within`, which has no failing case, a stage with no label.
  """
  @spec process_module_findings([module()] | nil) :: [Finding.t()]
  def process_module_findings(processes \\ nil) do
    for module <- processes || EhosContract.Registry.processes(),
        %{model: model, declarations: declarations, at: at} <- [Links.process(module)],
        finding <-
          process_rules(
            Model.process(model),
            inspect(module),
            at,
            fn promise -> located(declarations.promises, promise.name) || at end
          ) ++ unlabelled_stages(Model.process(model), inspect(module), declarations, at) do
      finding
    end
  end

  # Plan DD, L4 (#326): the owner's view names a stage by its label.
  defp unlabelled_stages(process, name, declarations, at) do
    for %{label: nil} = stage <- process.stages do
      Finding.new(
        "owner-view-without-label",
        "stage #{inspect(stage.name)} of process #{inspect(process.name)} has no label, so the " <>
          "owner's view names it as the code does (#{name})",
        located(declarations.stages, stage.name) || at
      )
    end
  end

  # The rules about a process module: `name` is the module's, as a message names it.
  defp process_rules(process, name, at, promise_at) do
    accountable =
      if process.accountable == nil,
        do: [
          Finding.new(
            "process-without-accountable",
            "process #{inspect(process.name)} names no `accountable` role, so a finding about it " <>
              "has no addressee (#{name})",
            at
          )
        ],
        else: []

    unverified =
      for %{unverified: true} = value <- [process.deadline] do
        Finding.new(
          "unverified-declaration",
          "process #{inspect(process.name)}: `deadline` = #{inspect({value.amount, value.unit})} " <>
            "is not confirmed by the process owner — it does not count towards the evidence report " <>
            "(#{name})",
          at
        )
      end ++
        for %{unverified: true} = promise <- process.promises do
          Finding.new(
            "unverified-declaration",
            "process #{inspect(process.name)}: promise #{inspect(promise.name)} is not confirmed by " <>
              "the process owner — it is still evaluated, but it does not count towards the " <>
              "evidence report's aggregate (#{name})",
            promise_at.(promise)
          )
        end

    unfalsifiable =
      for %{within: nil} = promise <- process.promises do
        Finding.new(
          "promise-without-within",
          "promise #{inspect(promise.name)} has no `within`, so it has no failing case: any " <>
            "#{inspect(promise.eventually)} after #{inspect(promise.from)} satisfies it and a run " <>
            "with none stays pending for ever (#{name})",
          promise_at.(promise)
        )
      end

    accountable ++ unverified ++ unfalsifiable
  end

  defp located(declarations, name) do
    case Enum.find(declarations, &(&1.name == name)) do
      nil -> nil
      declaration -> Links.at(declaration)
    end
  end

  defp decides?(model, unit), do: Enum.any?(model.commands, &(&1.unit == unit.name))

  # Plan DD, V2 (#338): reading an older row of such a unit calls a function of its code.
  defp upcasts_by_function?(model, unit) do
    Enum.any?(
      model.events,
      &(&1.unit == unit.name and
          Enum.any?(Map.get(&1, :upcasts, []), fn s -> Map.has_key?(s, :function) end))
    )
  end

  # What dispatch looks an implementation up for: every unit, every consumer, and
  # every query, which `EhosContract.query/3` answers through its module;
  # and every domain service, which a decision calls through the contract.
  defp implemented_findings(%{model: model, at: at}) do
    wanted =
      for(
        u <- model.units,
        decides?(model, u) or upcasts_by_function?(model, u),
        do: {u.kind, u.name}
      ) ++
        for(p <- model.policies, do: {:policy, p.name}) ++
        for(e <- model.effects, do: {:effect, e.name}) ++
        for(pm <- model.process_managers, do: {:process_manager, pm.name}) ++
        for(r <- model.read_models, do: {:read_model, r.name}) ++
        for(q <- model.queries, do: {:query, q.name}) ++
        for s <- model.domain_services, do: {:domain_service, s.name}

    declarations = EhosContract.Implementations.index(model.module).declarations

    missing =
      for {kind, name} <- wanted,
          not Map.has_key?(declarations, {model.module, kind, name}),
          do: "#{kind} #{name}"

    cond do
      wanted == [] or missing == [] ->
        []

      length(missing) == length(wanted) ->
        [
          Finding.new(
            "contract-without-implementation",
            "#{inspect(model.module)} has no implementation, which a contract may: nothing " <>
              "of it can be dispatched, and its report is of a process nobody runs",
            at
          )
        ]

      true ->
        [
          Finding.new(
            "declaration-without-implementation",
            "#{inspect(model.module)} implements some declarations and not " <>
              "#{Enum.join(missing, ", ")}, which dispatch will refuse to run, or whose " <>
              "older rows, read through a function of the unit's code, will not be read",
            at
          )
        ]
    end
  end

  @doc """
  What `mix ehos_contract.check` says when an application opens nothing to an AI
  assistant (#718): one notice for the whole of `contracts`, with the count of the
  capabilities a person can use, when there is at least one and neither any contract
  nor its domain declares `@behaviour EhosContract.Assistant`.

  One notice, not one per domain: it tells a team that the feature exists, and a team
  that opened one domain knows it. A notice, not a warning, since a team may keep every
  capability hidden on purpose.

  `contracts` are contract modules; `nil` reads `EhosContract.Registry.contracts/0`.
  A module that is not a compiled contract raises `ArgumentError` (`Model.fetch/1`).
  A contract whose domain is not compiled is left out of the count, since its
  capabilities are not known, but it still keeps the notice away when it declares
  the behaviour.

      EhosContract.Check.assistant_findings([Clinic.Contracts.Visits])
      #=> [%EhosContract.Check.Finding{rule: "capabilities-without-assistant", level: :info,
      #=>    message: "4 capabilities that a person can use are hidden from an AI assistant, ..."}]
  """
  @spec assistant_findings([module()] | nil) :: [Finding.t()]
  def assistant_findings(contracts \\ nil) do
    models =
      (contracts || EhosContract.Registry.contracts())
      |> Enum.map(&Model.fetch/1)
      |> Enum.uniq_by(& &1.module)

    # A contract may name a domain that is not compiled; its capabilities are not known.
    pairs = for model <- models, %{} = domain <- [Links.domain(model.domain)], do: {model, domain}

    opened? =
      Enum.any?(models, &assistant?(&1.module)) or
        Enum.any?(pairs, fn {_model, domain} -> assistant?(domain.module) end)

    # With neither declaring the behaviour, `decide/2` asks no callback: every
    # capability it lists is hidden.
    hidden =
      if opened?,
        do: 0,
        else:
          Enum.sum_by(pairs, fn {model, domain} ->
            {decisions, _problems} = Decision.decide(model, domain)
            length(decisions)
          end)

    if hidden > 0 do
      [
        Finding.new(
          "capabilities-without-assistant",
          "#{hidden} #{if hidden == 1, do: "capability", else: "capabilities"} that a person " <>
            "can use #{if hidden == 1, do: "is", else: "are"} hidden from an AI assistant, " <>
            "because no contract and no domain implements `EhosContract.Assistant`. To open " <>
            "one, see \"Open a capability to an AI assistant\" in docs/contract.md"
        )
      ]
    else
      []
    end
  end

  # As `EhosContract.Assistant.Decision` reads it: a module implements the behaviour only
  # when it declares it.
  defp assistant?(module) do
    behaviours = module.module_info(:attributes) |> Keyword.get_values(:behaviour)
    EhosContract.Assistant in List.flatten(behaviours)
  end

  @doc """
  The rules between modules, L3, repeated as errors for a project that does not run
  them on every compile (v2 §6, L5; plan EL1): one whose `compilers` has no
  `:ehos_contract`. `modules` gives the project's compiled modules, and is called
  only for such a project: one that registers the compiler gets nothing here, since
  its build already failed on each, and reads no `.beam` for it.
  """
  @spec compiler_findings([atom()], (-> [module()])) :: [Finding.t()]
  def compiler_findings(compilers, modules) do
    if :ehos_contract in compilers,
      do: [],
      else: modules.() |> Links.check() |> Enum.map(&Finding.compiler/1)
  end

  @doc """
  Whether there is nothing at all to check.

  **A report of `0 errors, 0 warnings, 0 notices` is what a healthy repository looks
  like, and it is also what an engine scanning the wrong application looks like.** The
  two are indistinguishable, and the second one happened here the first time the
  engine compiled as its own package: it defaulted to its own name, scanned itself,
  found no contracts and said everything was fine.

  Configuration fixed the default; it did not fix the silence. `EhosContract.Registry.load!/1`
  raises for an application that is not loaded — a typo — but an application that is
  loaded and simply holds no contracts is not a typo and cannot be distinguished from
  one that does, so the scan returns nothing and every check downstream iterates over
  an empty list and finds nothing wrong.

  A warning rather than an error, because it is the true state of a repository on the
  day before its first contract, and a check that fails a build for being new gets
  removed before it ever catches the real case.
  """
  @spec no_contracts?([module()] | nil) :: boolean()
  def no_contracts?(contracts \\ nil),
    do: (contracts || EhosContract.Registry.contracts()) == []
end
