defmodule EhosContract.GraphRenderer.Business.Items do
  # A set of documents read into what a business description says: scopes (the application
  # as a whole, each context, each process module), each a list of items in the order they are
  # written. An item is the smallest statement that reads alone: a term, a rule, a decision with
  # its examples, a stage. It holds its Markdown, what the budget counts, and the facts a diff
  # compares (#807).
  #
  # A rule is one line, never two rules joined on one: under a unit a bullet, with the decisions
  # it refuses, and under a value, a reaction, a question or a calculation a line "Rule: ...". A
  # decision's own rule is a rule of its unit, so a decision's block holds no rule.
  #
  # Only what a business reader needs is printed: labels, descriptions, terms, scenario titles,
  # durations and the labels of enum members. Never an id, a name a label stands for, a field,
  # `source`, delivery, the seed or the wire. A declaration without a label is written by its
  # name, spaced: the one place a name of the code can appear.
  @moduledoc false

  alias EhosContract.GraphRenderer.Business.Set
  alias EhosContract.GraphRenderer.Words

  defmodule Scope do
    @moduledoc false
    defstruct [:kind, :key, :heading, :title, :frame, contracts: [], items: [], words: []]

    @type t :: %__MODULE__{
            kind: :domain | :context | :process,
            key: String.t(),
            heading: String.t(),
            title: String.t() | nil,
            frame: String.t(),
            contracts: [String.t()],
            items: [EhosContract.GraphRenderer.Business.Items.Item.t()],
            words: [%{key: term(), text: String.t(), head: String.t(), sub: [String.t()]}]
          }
  end

  defmodule Item do
    @moduledoc false
    defstruct [
      :kind,
      :key,
      :contract,
      :scope,
      :anchor,
      :where,
      :head,
      path: [],
      style: :bullet,
      sub: [],
      facts: %{},
      rules: 0,
      note: false
    ]

    @type t :: %__MODULE__{}
  end

  @context_map [
    {"partnership", "works in partnership with"},
    {"shared_kernel", "shares a kernel with"},
    {"customer_supplier", "supplies"},
    {"conformist", "is followed as it is by"},
    {"anticorruption_layer", "is translated, through a layer, by"},
    {"open_host_service", "offers an open service to"},
    {"published_language", "publishes a shared language to"},
    {"separate_ways", "goes its own way, apart from"}
  ]

  @directions %{
    "inbound" => "it calls the application",
    "outbound" => "the application calls it",
    "bidirectional" => "each calls the other"
  }

  @doc "The scopes of `set`: the overview, each context in the domain's order, each process."
  @spec scopes(Set.t()) :: [Scope.t()]
  def scopes(%Set{} = set) do
    ix = index(set)
    contexts = Enum.map(nodes(ix.domain, "context"), &context(ix, &1))
    scopes = [overview(ix)] ++ contexts ++ processes(ix)
    statements = for scope <- scopes, item <- scope.items, do: {item.kind, item.key}
    once!(Enum.map(scopes, & &1.key) ++ statements)
    scopes
  end

  # The comparison finds a scope by its key, and a statement by its kind and key, so a second one
  # could hide a change.
  defp once!(keys) do
    with [key | _] <- keys -- Enum.uniq(keys) do
      raise ArgumentError,
            "two statements have one id or name: #{inspect(key, printable_limit: 80)}"
    end
  end

  # ---- the index: labels by id, and what issues each command --------------------------------

  defp index(set) do
    contracts = set.contracts |> Enum.sort() |> Enum.map(&elem(&1, 1))
    processes = set.processes |> Enum.sort() |> Enum.map(&elem(&1, 1))

    nodes =
      Enum.reduce([set.domain | contracts ++ processes], %{}, fn doc, acc ->
        Enum.reduce(all_nodes(doc), acc, &Map.put_new(&2, &1["id"], &1))
      end)

    issues_to =
      for doc <- contracts, relation <- rels(doc, "issues"), reduce: %{} do
        acc -> Map.update(acc, relation["to"], [{doc, relation}], &(&1 ++ [{doc, relation}]))
      end

    %{set: set, domain: set.domain, nodes: nodes, issues_to: issues_to}
  end

  defp all_nodes(doc) do
    for {_kind, list} <- Enum.sort(doc["nodes"] || %{}),
        is_list(list),
        node <- list,
        is_map(node) and is_binary(node["id"]),
        do: node
  end

  # ---- the overview -----------------------------------------------------------------------------

  defp overview(ix) do
    d = ix.domain
    subdomains = Map.new(nodes(d, "subdomain"), &{&1["id"], &1})

    items =
      Enum.map(nodes(d, "context"), &context_entry(&1, subdomains)) ++
        Enum.map(nodes(d, "process"), &process_entry/1) ++
        for(a <- nodes(d, "actor"), a["actor_kind"] != "seed", do: actor(ix, d, a)) ++
        Enum.map(nodes(d, "external"), &external/1) ++
        context_map(ix, d) ++
        Enum.map(nodes(d, "subject"), &subject/1) ++
        values(d, nil)

    scope(
      :domain,
      d["domain"],
      "Overview",
      "The business of this application as a whole: its contexts and processes, who acts in it, " <>
        "and the systems it depends on.",
      items,
      words(nodes(d, "context"))
    )
  end

  defp context_entry(context, subdomains) do
    subdomain = subdomains[context["subdomain"]]
    in_subdomain = subdomain && "#{subdomain["type"]} subdomain #{title(subdomain)}"

    item(
      kind: :context,
      key: context["id"],
      path: ["## Contexts"],
      head: "**#{title(context)}**" <> if(in_subdomain, do: ", in the #{in_subdomain}", else: ""),
      facts: %{"label" => title(context), "subdomain" => in_subdomain}
    )
  end

  defp process_entry(process) do
    item(
      kind: :process_entry,
      key: process["id"],
      path: ["## Processes"],
      head: "**#{title(process)}**" <> described(process["description"]),
      facts: %{"label" => title(process), "description" => process["description"]}
    )
  end

  defp actor(ix, d, actor) do
    kind = if actor["actor_kind"] == "system", do: "a system", else: "a person"

    stands_for =
      for r <- rels(d, "backed_by"), r["from"] == actor["id"], l = label(ix, r["to"]), do: l

    context = actor["context"] && label(ix, actor["context"])
    responsibilities = Enum.map(actor["responsibilities"] || [], &title/1)

    item(
      kind: :actor,
      key: actor["id"],
      path: ["## Who acts"],
      head:
        "**#{title(actor)}**, #{kind}" <>
          if(stands_for != [], do: ", standing for #{Enum.join(stands_for, ", ")}", else: "") <>
          if(context, do: ", in #{context}", else: ""),
      sub: lines([list("Answers for: ", responsibilities)]),
      facts: %{
        "label" => title(actor),
        "kind" => kind,
        "stands_for" => set(stands_for),
        "context" => context,
        "responsibilities" => set(responsibilities)
      }
    )
  end

  defp external(external) do
    direction = @directions[external["direction"]]
    latency = is_map(external["expected_latency"]) && Words.duration(external["expected_latency"])
    operations = Enum.map(external["operations"] || [], &title/1)

    item(
      kind: :external,
      key: external["id"],
      path: ["## External systems"],
      head: "**#{title(external)}**" <> if(direction, do: ", #{direction}", else: ""),
      sub:
        lines([
          external["unavailable_looks_like"] &&
            "When it is down: #{external["unavailable_looks_like"]}",
          latency && "It usually answers within #{latency}.",
          list("What it is asked: ", operations)
        ]),
      facts: %{
        "label" => title(external),
        "direction" => direction,
        "unavailable" => external["unavailable_looks_like"],
        "latency" => latency || nil,
        "operations" => set(operations)
      }
    )
  end

  defp context_map(ix, d) do
    for {type, words} <- @context_map,
        relation <- rels(d, type),
        from = label(ix, relation["from"]),
        to = label(ix, relation["to"]) do
      item(
        kind: :relation,
        key: relation["id"],
        path: ["## How the contexts relate"],
        head: "#{from} #{words} #{to}",
        facts: %{"from" => from, "relation" => words, "to" => to}
      )
    end
  end

  defp subject(subject) do
    item(
      kind: :subject,
      key: subject["id"],
      path: ["## Whose personal data it keeps"],
      head: "**#{title(subject)}**",
      facts: %{"label" => title(subject)}
    )
  end

  # The values of a context, or of none: those with a unit, labelled members or rules.
  defp values(d, context_id) do
    for value <- nodes(d, "value"), value["context"] == context_id, item = value(value), do: item
  end

  defp value(value) do
    members = members(value["type"])
    rules = value["invariants"] || []

    if value["unit"] == nil and members == [] and rules == [] do
      nil
    else
      item(
        kind: :value,
        key: value["id"],
        path: ["## Values"],
        head:
          "**#{title(value)}**" <>
            if(value["unit"], do: ", in #{value["unit"]}", else: "") <>
            if(members != [], do: ", one of: #{Enum.join(members, ", ")}", else: ""),
        sub: rule_lines(rules),
        facts: %{
          "label" => title(value),
          "unit" => value["unit"],
          "members" => members,
          "rules" => named(rules)
        },
        rules: length(rules)
      )
    end
  end

  defp members(%{"enum" => members}) do
    if Enum.any?(members, &is_binary(&1["label"])),
      do: Enum.map(members, &(&1["label"] || spaced(&1["value"]))),
      else: []
  end

  defp members(_type), do: []

  # ---- a context ------------------------------------------------------------------------------

  defp context(ix, context) do
    d = ix.domain
    subdomain = Enum.find(nodes(d, "subdomain"), &(&1["id"] == context["subdomain"]))
    contracts = contracts_of(ix, context["id"])
    docs = for {_name, doc} <- contracts, doc, do: doc

    missing =
      if Enum.any?(contracts, &(elem(&1, 1) == nil)),
        do: [
          item(
            kind: :missing,
            key: "missing:" <> context["id"],
            style: :para,
            head:
              "One of its contracts has no document here, so part of this context is not described.",
            note: true
          )
        ],
        else: []

    of_each = fn read ->
      for doc <- docs, item <- read.(doc), do: %{item | contract: doc["contract"]}
    end

    items =
      missing ++
        of_each.(&purpose/1) ++
        terms(context) ++
        values(d, context["id"]) ++
        of_each.(&units(ix, &1)) ++
        of_each.(&policies(ix, &1)) ++
        of_each.(&effects(ix, &1)) ++
        of_each.(&managers(ix, &1)) ++
        of_each.(&queries(ix, &1)) ++
        of_each.(&calculations/1)

    frame =
      "A context of the application" <>
        if(subdomain,
          do: ", in its #{subdomain["type"]} subdomain #{title(subdomain)}.",
          else: "."
        )

    scope = scope(:context, context["id"], title(context), frame, items, words([context]))
    %{scope | contracts: Enum.map(contracts, &elem(&1, 0))}
  end

  # The contracts of a context, `{name, document or nil}`: those the domain names, in its order,
  # then documents it does not name, by name.
  defp contracts_of(ix, context_id) do
    declared = nodes(ix.domain, "contract")
    names = MapSet.new(declared, & &1["name"])

    named =
      for contract <- declared,
          contract["context"] == context_id,
          do: {contract["name"], ix.set.contracts[contract["name"]]}

    others =
      for {name, doc} <- Enum.sort(ix.set.contracts),
          not MapSet.member?(names, name),
          doc["context"] == context_id,
          do: {name, doc}

    named ++ others
  end

  defp purpose(%{"description" => description} = doc) when is_binary(description) do
    [
      item(
        kind: :purpose,
        key: "contract:" <> doc["contract"],
        path: ["## What it is for"],
        style: :para,
        head: description,
        facts: %{"text" => description}
      )
    ]
  end

  defp purpose(_doc), do: []

  defp terms(context) do
    for term <- context["terms"] || [] do
      avoid = Enum.map(term["avoid"] || [], &avoided/1)
      translations = Enum.map(term["translations"] || [], &translation/1)

      item(
        kind: :term,
        key: {context["id"], term["text"]},
        path: ["## Words"],
        head: "**#{term["text"]}**" <> described(term["definition"]),
        sub: lines([list("Not to be called: ", avoid)]) ++ translations,
        facts: %{
          "text" => term["text"],
          "definition" => term["definition"],
          "avoid" => set(avoid),
          "translations" => set(translations)
        }
      )
    end
  end

  defp avoided(%{"text" => text, "reason" => reason}) when is_binary(reason),
    do: "#{text} (#{reason})"

  defp avoided(%{"text" => text}), do: text

  defp translation(translation) do
    avoid = Enum.map(translation["avoid"] || [], &avoided/1)

    "In #{translation["language"]}: **#{translation["text"]}**" <>
      described(translation["definition"]) <>
      if(avoid != [], do: " (not to be called: #{Enum.join(avoid, "; ")})", else: "")
  end

  # ---- a unit: its states, rules, decisions and recorded facts ---------------------------------

  defp units(ix, c) do
    Enum.flat_map(nodes(c, "unit"), fn unit ->
      at = ["## #{title(unit)}"]
      statuses = for status <- nodes(c, "status"), status["unit"] == unit["id"], do: status
      ids = MapSet.new(statuses, & &1["id"])
      under = [anchor: {:unit, unit["id"]}, where: title(unit)]
      commands = for command <- nodes(c, "command"), command["unit"] == unit["id"], do: command

      # A decision's own rules, after the unit's: each is a rule line that names the decision.
      own =
        for command <- commands,
            constraint <- nodes(c, "constraint"),
            constraint["of"] == command["id"],
            do: constraint

      [item(kind: :unit, key: unit["id"], path: at, facts: %{"label" => title(unit)})] ++
        Enum.map(statuses, &status(&1, at, under)) ++
        for(r <- rels(c, "enters"), r["to"] in ids, i = enters(ix, r, at, under), do: i) ++
        for(r <- rels(c, "transition"), r["from"] in ids, i = transition(ix, r, at, under), do: i) ++
        for(i <- nodes(c, "invariant"), i["of"] == unit["id"], do: rule(ix, c, i, at, under)) ++
        Enum.map(own, &rule(ix, c, &1, at, under)) ++
        Enum.map(commands, &command(ix, c, &1, at, unit)) ++
        recorded(ix, c, unit, at, under)
    end)
  end

  defp status(status, at, under) do
    item(
      [
        kind: :status,
        key: status["id"],
        path: at ++ ["### States"],
        head: "**#{title(status)}**" <> if(status["final"], do: ", final", else: ""),
        facts: %{"label" => title(status), "final" => status["final"] == true}
      ] ++ under
    )
  end

  defp enters(ix, relation, at, under) do
    state = label(ix, relation["to"])
    event = label(ix, relation["from"])

    state && event &&
      item(
        [
          kind: :enters,
          key: relation["id"],
          path: at ++ ["### States"],
          head: "Starts as **#{state}** when #{event}",
          facts: %{"state" => state, "when" => event}
        ] ++ under
      )
  end

  defp transition(ix, relation, at, under) do
    from = label(ix, relation["from"])
    to = label(ix, relation["to"])
    event = label(ix, relation["event"])

    from && to && event &&
      item(
        [
          kind: :transition,
          key: relation["id"],
          path: at ++ ["### States"],
          head: "From **#{from}** to **#{to}** when #{event}",
          facts: %{"from" => from, "to" => to, "when" => event}
        ] ++ under
      )
  end

  defp rule(ix, c, rule, at, under) do
    refuses = refuses(ix, c, rule)

    item(
      [
        kind: :rule,
        key: rule["id"],
        path: at ++ ["### Rules"],
        head: title(rule),
        sub: lines([list("Refuses: ", refuses, ", ", ".")]),
        facts: %{"label" => title(rule), "refuses" => set(refuses)},
        rules: 1
      ] ++ under
    )
  end

  # The decisions refused when `rule` would be broken: the one it is a rule of, then those a
  # `refused_on` relation names.
  defp refuses(ix, c, rule) do
    of = if is_binary(rule["of"]) and kind(rule["of"]) == "command", do: [rule["of"]], else: []
    named = for r <- rels(c, "refused_on"), r["to"] == rule["id"], do: r["from"]
    for id <- Enum.uniq(of ++ named), l = label(ix, id), do: l
  end

  defp command(ix, c, command, at, unit) do
    id = command["id"]

    decided =
      for r <- rels(c, "may_issue"),
          r["to"] == id,
          person?(ix, r["from"]),
          l = label(ix, r["from"]),
          do: l

    named? = is_binary(command["actor_is"])
    automatic = Enum.uniq(automatic(ix, id) ++ fired(ix, c, id))
    only_while = for r <- rels(c, "allowed_in"), r["from"] == id, l = label(ix, r["to"]), do: l
    records = for r <- rels(c, "emits"), r["from"] == id, l = label(ix, r["to"]), do: l

    examples =
      for s <- scenarios(c, "unit"), get_in(s, ["command", "command"]) == id, do: s["description"]

    only = "only the one the #{title(unit)} names"

    decided_line =
      cond do
        decided != [] and named? -> "Decided by: #{Enum.join(decided, ", ")}, #{only}."
        decided != [] -> "Decided by: #{Enum.join(decided, ", ")}."
        named? -> "Decided by: #{only}."
        true -> nil
      end

    item(
      kind: :command,
      key: id,
      anchor: {:unit, unit["id"]},
      where: title(unit),
      path: at ++ ["### Decisions"],
      head: "**#{title(command)}**" <> described(command["description"]),
      sub:
        lines([
          decided_line,
          list("Done automatically: ", automatic, "; ", "."),
          list("Only while: ", only_while, ", ", "."),
          list("Records: ", records, ", ", "."),
          list("Examples: ", examples)
        ]),
      facts: %{
        "label" => title(command),
        "description" => command["description"],
        "decided_by" => set(decided),
        "only_named" => named?,
        "automatic" => set(automatic),
        "only_while" => set(only_while),
        "records" => set(records),
        "examples" => set(examples)
      }
    )
  end

  # How a command is issued without a person: by a policy, when the events it takes happen; by a
  # process manager, on the event or the timer of that very relation.
  defp automatic(ix, command_id) do
    for {doc, relation} <- Map.get(ix.issues_to, command_id, []),
        reaction = label(ix, relation["from"]) do
      case kind(relation["from"]) do
        "process_manager" ->
          way(ix, relation["on"], relation["phase"]) <> " (#{reaction})"

        _policy ->
          taken(ix, doc, relation["from"], reaction)
      end
    end
  end

  # What a policy takes before it issues: the events that `handled_by` leads to it.
  defp taken(ix, doc, policy, reaction) do
    events =
      for h <- rels(doc, "handled_by"), h["to"] == policy, l = label(ix, h["from"]), do: l

    if events == [],
      do: "by #{reaction}",
      else: "when #{Enum.join(events, " or ")} (#{reaction})"
  end

  defp fired(ix, c, command_id) do
    for r <- rels(c, "fires"),
        r["to"] == command_id,
        manager = label(ix, Map.get(ix.nodes, r["from"], %{})["process_manager"]),
        do: way(ix, r["from"], "run") <> " (#{manager})"
  end

  defp way(ix, on, phase) do
    on_label = label(ix, on)

    trigger =
      cond do
        on_label == nil -> nil
        kind(on) == "timer" -> "when #{on_label} rings"
        true -> "when #{on_label}"
      end

    run = if phase == "start", do: "as a run starts", else: "during a run"
    Enum.join(lines([trigger, run]), ", ")
  end

  defp recorded(ix, c, unit, at, under) do
    for event <- nodes(c, "event"),
        event["unit"] == unit["id"],
        who =
          for(
            r <- rels(c, "may_record"),
            r["to"] == event["id"],
            person?(ix, r["from"]),
            l = label(ix, r["from"]),
            do: l
          ),
        who != [] do
      examples =
        for s <- scenarios(c, "record"),
            get_in(s, ["record", "event"]) == event["id"],
            do: s["description"]

      item(
        [
          kind: :recorded,
          key: event["id"],
          path: at ++ ["### Recorded facts"],
          head: "**#{title(event)}**" <> described(event["description"]),
          sub: lines([list("Recorded by: ", who, ", ", "."), list("Examples: ", examples)]),
          facts: %{
            "label" => title(event),
            "description" => event["description"],
            "recorded_by" => set(who),
            "examples" => set(examples)
          }
        ] ++ under
      )
    end
  end

  # ---- what happens by itself ----------------------------------------------------------------

  @by_itself "## What happens by itself"

  defp policies(ix, c) do
    for policy <- nodes(c, "policy") do
      id = policy["id"]
      events = for r <- rels(c, "handled_by"), r["to"] == id, l = label(ix, r["from"]), do: l

      issues =
        Enum.uniq(for r <- rels(c, "issues"), r["from"] == id, l = label(ix, r["to"]), do: l)

      rules = rules_of(c, id)
      examples = for s <- scenarios(c, "policy"), s["target"] == id, do: s["description"]

      item(
        kind: :policy,
        key: id,
        path: [@by_itself],
        head:
          "**#{title(policy)}**" <>
            if(events != [], do: ": when #{Enum.join(events, " or ")}", else: "") <>
            if(issues != [], do: ", it issues #{Enum.join(issues, ", ")}", else: ""),
        sub: rule_lines(rules) ++ lines([list("Examples: ", examples)]),
        facts: %{
          "label" => title(policy),
          "when" => set(events),
          "issues" => set(issues),
          "rules" => named(rules),
          "examples" => set(examples)
        },
        rules: length(rules)
      )
    end
  end

  defp effects(ix, c) do
    for effect <- nodes(c, "effect") do
      id = effect["id"]
      events = for r <- rels(c, "handled_by"), r["to"] == id, l = label(ix, r["from"]), do: l
      asks = for r <- rels(c, "calls"), r["from"] == id, a = ask(ix, r), do: a
      rules = rules_of(c, id)

      item(
        kind: :effect,
        key: id,
        path: [@by_itself],
        head:
          "**#{title(effect)}**" <>
            if(events != [], do: ": when #{Enum.join(events, " or ")}", else: "") <>
            if(asks != [], do: ", it asks #{Enum.join(asks, "; ")}", else: ""),
        sub: rule_lines(rules),
        facts: %{
          "label" => title(effect),
          "when" => set(events),
          "asks" => set(asks),
          "rules" => named(rules)
        },
        rules: length(rules)
      )
    end
  end

  # An external system, and the label of the operation asked of it when it has one: never the
  # operation's name.
  defp ask(ix, relation) do
    external = Map.get(ix.nodes, relation["to"], %{})
    operation = Enum.find(external["operations"] || [], &(&1["name"] == relation["operation"]))

    case {label(ix, relation["to"]), operation} do
      {nil, _operation} -> nil
      {system, %{"label" => label}} when is_binary(label) -> "#{system}: #{label}"
      {system, _unlabelled} -> system
    end
  end

  defp managers(ix, c) do
    Enum.flat_map(nodes(c, "process_manager"), fn manager ->
      id = manager["id"]
      name = title(manager)
      at = [@by_itself, "### #{name}"]
      under = [anchor: {:manager, id}, where: name]
      starts = for r <- rels(c, "starts"), r["to"] == id, l = label(ix, r["from"]), do: l
      ends = for r <- rels(c, "ends"), r["to"] == id, l = label(ix, r["from"]), do: l
      rules = rules_of(c, id)
      examples = for s <- scenarios(c, "process_manager"), s["target"] == id, do: s["description"]

      head =
        if(starts != [], do: "A run starts when #{Enum.join(starts, " or ")}", else: "A run") <>
          if(ends != [], do: " and ends when #{Enum.join(ends, " or ")}", else: "")

      [
        item(
          kind: :manager,
          key: id,
          path: at,
          head: head,
          sub: rule_lines(rules) ++ lines([list("Examples: ", examples)]),
          facts: %{
            "label" => name,
            "starts" => set(starts),
            "ends" => set(ends),
            "rules" => named(rules),
            "examples" => set(examples)
          },
          rules: length(rules)
        )
      ] ++ ways(ix, c, id, at, under) ++ timers(ix, c, id, at, under)
    end)
  end

  # Each way into a run: the event or timer a step acts on, and whether it starts the run.
  defp ways(ix, c, id, at, under) do
    steps =
      for type <- ["issues", "sets", "cancels"],
          r <- rels(c, type),
          r["from"] == id,
          do: {type, r}

    # The ways that start a run first, then the others in the order the document gives them.
    keys =
      steps
      |> Enum.map(fn {_type, r} -> {r["on"], r["phase"]} end)
      |> Enum.uniq()
      |> Enum.sort_by(fn {_on, phase} -> phase != "start" end)

    for {on, phase} = key <- keys do
      what = fn type ->
        Enum.uniq(
          for {^type, r} <- steps, {r["on"], r["phase"]} == key, l = label(ix, r["to"]), do: l
        )
      end

      {issues, sets, cancels} = {what.("issues"), what.("sets"), what.("cancels")}
      trigger = way(ix, on, phase)

      clauses =
        lines([
          list("it issues ", issues, ", ", ""),
          list("it sets ", sets, ", ", ""),
          list("it cancels ", cancels, ", ", "")
        ])

      item(
        [
          kind: :way,
          key: {id, on, phase},
          path: at,
          head:
            String.capitalize(String.first(trigger)) <>
              String.slice(trigger, 1..-1//1) <> ": " <> Enum.join(clauses, "; "),
          facts: %{
            "when" => trigger,
            "issues" => set(issues),
            "sets" => set(sets),
            "cancels" => set(cancels)
          }
        ] ++ under
      )
    end
  end

  defp timers(ix, c, id, at, under) do
    for timer <- nodes(c, "timer"), timer["process_manager"] == id do
      timing =
        cond do
          is_map(timer["wait"]) -> "after #{Words.duration(timer["wait"])}"
          timer["at"] -> "at a moment the run holds"
          true -> nil
        end

      fires = for r <- rels(c, "fires"), r["from"] == timer["id"], l = label(ix, r["to"]), do: l

      item(
        [
          kind: :timer,
          key: timer["id"],
          path: at,
          head:
            "**#{title(timer)}** rings" <>
              if(timing, do: " #{timing}", else: "") <>
              if(fires != [], do: ", then #{Enum.join(fires, ", ")}", else: ""),
          facts: %{"label" => title(timer), "timing" => timing, "fires" => set(fires)}
        ] ++ under
      )
    end
  end

  # ---- questions and calculations ------------------------------------------------------------

  defp queries(ix, c) do
    for query <- nodes(c, "query") do
      id = query["id"]

      asked =
        for r <- rels(c, "may_ask"),
            r["to"] == id,
            person?(ix, r["from"]),
            l = label(ix, r["from"]),
            do: l

      rules = rules_of(c, id)
      examples = for s <- scenarios(c, "query"), s["target"] == id, do: s["description"]

      item(
        kind: :query,
        key: id,
        path: ["## Questions it answers"],
        head: "**#{title(query)}**" <> described(query["description"]),
        sub:
          lines([list("Asked by: ", asked, ", ", ".")]) ++
            rule_lines(rules) ++ lines([list("Examples: ", examples)]),
        facts: %{
          "label" => title(query),
          "description" => query["description"],
          "asked_by" => set(asked),
          "rules" => named(rules),
          "examples" => set(examples)
        },
        rules: length(rules)
      )
    end
  end

  defp calculations(c) do
    Enum.flat_map(nodes(c, "domain_service"), fn service ->
      at = ["## Calculations", "### #{title(service)}"]

      if service["functions_unknown"] do
        [
          item(
            kind: :service_note,
            key: service["id"],
            path: at,
            style: :para,
            head: "Its calculations are not described here.",
            note: true
          )
        ]
      else
        for function <- service["functions"] || [] do
          rules = function["rules"] || []

          item(
            kind: :function,
            key: {service["id"], function["name"]},
            anchor: {:service, service["id"]},
            where: title(service),
            path: at,
            head: "**#{title(function)}**",
            sub: rule_lines(rules),
            facts: %{"label" => title(function), "rules" => named(rules)},
            rules: length(rules)
          )
        end
      end
    end)
  end

  # ---- processes --------------------------------------------------------------------------------

  @process_frame "A process of the application, which runs across its contexts."

  defp processes(ix) do
    declared = nodes(ix.domain, "process")
    names = MapSet.new(declared, & &1["name"])
    named = for process <- declared, do: {process, ix.set.processes[process["name"]]}

    others =
      for {name, doc} <- Enum.sort(ix.set.processes),
          not MapSet.member?(names, name),
          do: {%{"id" => "process:" <> name, "name" => name, "label" => doc["label"]}, doc}

    for {process, doc} <- named ++ others, do: process(ix, process, doc)
  end

  defp process(_ix, process, nil) do
    note =
      item(
        kind: :missing,
        key: "missing:" <> process["id"],
        style: :para,
        head: "It has no document here, so it is not described.",
        note: true
      )

    scope(:process, process["id"], title(process), @process_frame, [note], [])
  end

  defp process(ix, process, doc) do
    node = List.first(nodes(doc, "process")) || %{}
    description = doc["description"] || node["description"]
    accountable = for r <- rels(doc, "accountable_for"), l = label(ix, r["from"]), do: l
    deadline = is_map(node["deadline"]) && Words.duration(node["deadline"])
    unverified? = deadline != false and node["deadline"]["unverified"] == true
    stages = nodes(doc, "stage")

    deadline_line =
      deadline &&
        "A run should end within #{deadline} of its start" <>
          if(unverified?, do: ", not yet confirmed by the owner.", else: ".")

    head =
      item(
        kind: :process,
        key: process["id"],
        style: :para,
        head: description,
        sub: lines([list("Accountable: ", accountable, ", ", "."), deadline_line]),
        facts: %{
          "label" => title(process),
          "description" => description,
          "accountable" => set(accountable),
          "deadline" => deadline || nil,
          "deadline_unverified" => unverified?,
          "order" => Enum.map(stages, &title/1)
        }
      )

    items =
      [head] ++
        for({stage, n} <- Enum.with_index(stages, 1), do: stage(ix, doc, stage, n)) ++
        for(promise <- nodes(doc, "promise"), do: promise(ix, doc, promise))

    scope(
      :process,
      process["id"],
      title(process),
      @process_frame,
      items,
      words(nodes(ix.domain, "context"))
    )
  end

  defp stage(ix, doc, stage, n) do
    events =
      for event <- nodes(doc, "event"), event["stage"] == stage["id"], do: stage_event(ix, event)

    item(
      kind: :stage,
      key: stage["id"],
      path: ["## Stages"],
      head:
        "Stage #{n}, **#{title(stage)}**" <>
          if(events != [], do: ": #{Enum.join(events, "; ")}", else: ""),
      facts: %{"label" => title(stage), "events" => set(events)}
    )
  end

  defp stage_event(ix, event) do
    context =
      case Map.get(ix.nodes, event["contract"]) do
        %{"context" => context} when is_binary(context) -> label(ix, context)
        _unknown -> nil
      end

    title(event) <>
      if(context, do: " (#{context})", else: "") <>
      if(event["terminal"], do: ", which ends the run", else: "")
  end

  defp promise(ix, doc, promise) do
    id = promise["id"]
    to = fn type -> for r <- rels(doc, type), r["to"] == id, l = label(ix, r["from"]), do: l end
    within = is_map(promise["within"]) && Words.duration(promise["within"])
    or_else = to.("or_else")

    # Another event that also satisfies the promise, inside the same window. "Or else" reads as
    # what happens once the window is missed.
    kept_by =
      if within, do: "Also kept, within the same time, by: ", else: "Also kept by: "

    waits = for r <- rels(doc, "waits_on"), r["from"] == id, l = label(ix, r["to"]), do: l

    # No engine writes a promise's label yet, though the schema has one. A label alone does not
    # say what must happen, so it is written beside it.
    course = "Once #{Enum.join(to.("opens"), " or ")}, then #{Enum.join(to.("fulfils"), " or ")}"
    label = if is_binary(promise["label"]) and promise["label"] != "", do: promise["label"]
    text = label || course

    item(
      kind: :promise,
      key: id,
      path: ["## Promises"],
      head:
        text <>
          if(within, do: ", within #{within}", else: "") <>
          if(promise["unverified"], do: " (not yet confirmed by the owner)", else: ""),
      sub:
        lines([
          label && course <> ".",
          list(kept_by, or_else, ", ", "."),
          list("It waits on: ", waits, ", ", ".")
        ]),
      facts: %{
        "text" => text,
        "course" => label && course,
        "within" => within || nil,
        "unverified" => promise["unverified"] == true,
        "or_else" => set(or_else),
        "waits_on" => set(waits)
      },
      rules: 1
    )
  end

  # ---- helpers ------------------------------------------------------------------------------------

  defp scope(kind, key, heading, frame, items, words) do
    %Scope{
      kind: kind,
      key: key,
      heading: heading,
      frame: frame,
      items: Enum.map(items, &%{&1 | scope: key}),
      words: words
    }
  end

  # The words of `contexts` that have a translation, each as a part that uses the word and does
  # not define it carries it: the word, and its translations as "Words" writes them. A word two
  # of the contexts define says whose it is.
  defp words(contexts) do
    terms = for context <- contexts, term <- context["terms"] || [], do: {context, term}
    times = Enum.frequencies_by(terms, fn {_context, term} -> term["text"] end)

    for {context, term} <- terms, translations = term["translations"] || [], translations != [] do
      whose = if times[term["text"]] > 1, do: " (#{title(context)})", else: ""

      %{
        key: {context["id"], term["text"]},
        text: term["text"],
        head: "**#{term["text"]}**" <> whose,
        sub: Enum.map(translations, &translation/1)
      }
    end
  end

  # One line for each rule, whatever punctuation a rule holds.
  defp rule_lines(rules), do: Enum.map(rules, &("Rule: " <> title(&1)))

  defp item(fields), do: struct!(Item, fields)

  defp rules_of(c, id) do
    for rule <- nodes(c, "constraint") ++ nodes(c, "invariant"), rule["of"] == id, do: rule
  end

  defp named(rules), do: rules |> Enum.map(&{&1["name"], title(&1)}) |> Enum.sort()

  defp person?(ix, id), do: Map.get(ix.nodes, id, %{})["actor_kind"] != "seed"

  defp kind(id), do: id |> String.split(":", parts: 2) |> hd()

  defp nodes(doc, kind), do: get_in(doc, ["nodes", kind]) || []
  defp rels(doc, type), do: get_in(doc, ["relations", type]) || []
  defp scenarios(doc, group), do: get_in(doc, ["scenarios", group]) || []

  # The label of what an id names, or nil when no document holds it: a reference left dangling
  # is left out rather than written by a name of the code.
  defp label(ix, id) when is_binary(id) do
    case Map.get(ix.nodes, id) do
      nil -> nil
      node -> title(node)
    end
  end

  defp label(_ix, _id), do: nil

  defp title(%{"label" => label}) when is_binary(label) and label != "", do: label
  defp title(%{"name" => name}) when is_binary(name), do: spaced(name)
  defp title(_node), do: "?"

  defp spaced(name), do: String.replace(name, "_", " ")

  defp described(text) when is_binary(text) and text != "", do: ": " <> text
  defp described(_none), do: ""

  defp list(prefix, items, separator \\ "; ", ending \\ "")
  defp list(_prefix, [], _separator, _ending), do: nil
  defp list(prefix, items, separator, ending), do: prefix <> Enum.join(items, separator) <> ending

  defp lines(lines), do: Enum.filter(lines, &is_binary/1)

  defp set(list), do: list |> Enum.uniq() |> Enum.sort()
end
