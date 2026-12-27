defmodule EhosContract.GraphRenderer.Business.Compare do
  # What changed for the business between two sets' scopes, as scopes of change lines that
  # `Pack` writes like a description (#807).
  #
  # Items are matched by kind and key, and a key is a node's id. A scope is matched by its key,
  # then by a heading unique on both sides, so a context or process renamed in code compares
  # with itself. An item that went and one that came, of the same kind, in matched scopes,
  # under the same unit or manager and stating the same facts, are one item renamed in code,
  # and give nothing. Rules of one unit in the same words are one rule, whatever each refuses. Notes (a document missing, calculations not described) are
  # never compared.
  @moduledoc false

  alias EhosContract.GraphRenderer.Business.Items.{Item, Scope}

  @sections [
    rules: "## Rules",
    decisions: "## Decisions",
    states: "## States",
    purpose: "## What it is for",
    words: "## Words",
    values: "## Values",
    actors: "## Who acts",
    reactions: "## What happens by itself",
    questions: "## Questions it answers",
    calculations: "## Calculations",
    stages: "## Stages",
    promises: "## Promises",
    externals: "## External systems",
    contexts: "## Contexts and processes",
    newly:
      "## Newly described\n\nThese were not in the earlier description; they need not be new.",
    examples: "## Examples"
  ]

  @order @sections |> Enum.map(&elem(&1, 1)) |> Enum.with_index() |> Map.new()

  @kinds %{
    context: {"context", :contexts},
    process_entry: {"process", :contexts},
    relation: {"relation between contexts", :contexts},
    actor: {"role", :actors},
    subject: {"subject of personal data", :actors},
    external: {"external system", :externals},
    value: {"value", :values},
    purpose: {"purpose", :purpose},
    term: {"word", :words},
    unit: {"unit", :decisions},
    status: {"state", :states},
    enters: {"first state", :states},
    transition: {"move between states", :states},
    rule: {"rule", :rules},
    command: {"decision", :decisions},
    recorded: {"recorded fact", :decisions},
    policy: {"reaction", :reactions},
    effect: {"reaction", :reactions},
    manager: {"process manager", :reactions},
    way: {"step of a process manager", :reactions},
    timer: {"timer", :reactions},
    query: {"question", :questions},
    function: {"calculation", :calculations},
    process: {"process", :stages},
    stage: {"stage", :stages},
    promise: {"promise", :promises}
  }

  @names %{
    "description" => "Description",
    "decided_by" => "Decided by",
    "automatic" => "Done automatically",
    "only_while" => "Only while",
    "refuses" => "Refuses",
    "records" => "Records",
    "state" => "Starts as",
    "when" => "When",
    "from" => "From",
    "to" => "To",
    "recorded_by" => "Recorded by",
    "issues" => "Issues",
    "sets" => "Sets",
    "cancels" => "Cancels",
    "starts" => "A run starts when",
    "ends" => "A run ends when",
    "timing" => "Rings",
    "fires" => "Then",
    "asks" => "Asks",
    "asked_by" => "Asked by",
    "kind" => "Is",
    "stands_for" => "Stands for",
    "context" => "In",
    "responsibilities" => "Answers for",
    "direction" => "Calls",
    "unavailable" => "When it is down",
    "latency" => "Usually answers within",
    "operations" => "What it is asked",
    "subdomain" => "Subdomain",
    "definition" => "Definition",
    "avoid" => "Not to be called",
    "translations" => "Translations",
    "unit" => "Unit",
    "members" => "One of",
    "relation" => "Relation",
    "events" => "Events",
    "accountable" => "Accountable",
    "deadline" => "A run should end within",
    "course" => "What must happen",
    "within" => "Within",
    "or_else" => "Also kept by",
    "waits_on" => "Waits on",
    "examples" => "Examples"
  }

  @flags %{
    "final" => {"Now final", "No longer final"},
    "only_named" =>
      {"Now only the one it names decides", "No longer only the one it names decides"},
    "unverified" => {"Not yet confirmed by the owner", "Now confirmed by the owner"},
    "deadline_unverified" =>
      {"Its deadline is not yet confirmed by the owner",
       "Its deadline is now confirmed by the owner"}
  }

  @ordered ["members"]

  @frames %{
    domain: "What changed in the application as a whole since the earlier description.",
    context: "What changed in this context since the earlier description.",
    process: "What changed in this process since the earlier description."
  }

  @doc """
  The scopes of what changed from `before` to `after_set`, both cut to what both know, with what
  `full` (the after set before that cut) adds under "Newly described". Scopes with no change are
  left out.
  """
  @spec scopes([Scope.t()], [Scope.t()], [Scope.t()]) :: [Scope.t()]
  def scopes(before, after_set, full) do
    scope_map = match_scopes(before, after_set)
    changes = changes(before, after_set, scope_map)
    newly = newly(after_set, full)

    kept =
      for scope <- full,
          items = Map.get(changes, scope.key, []) ++ Map.get(newly, scope.key, []),
          items != [] do
        changed(scope, sort(items))
      end

    removed =
      for scope <- before, not Map.has_key?(scope_map, scope.key) do
        item = %Item{
          kind: :removed,
          key: scope.key,
          style: :para,
          head: "It is no longer part of the application."
        }

        # Without its words: no other part of the description defines them any more.
        changed(%{scope | words: []}, [item])
      end

    kept ++ removed
  end

  defp changed(%Scope{} = scope, items),
    do: %{
      scope
      | title: scope.heading <> " — what changed",
        frame: @frames[scope.kind],
        items: items
    }

  defp sort(items), do: Enum.sort_by(items, &section_index/1)

  defp section_index(%Item{path: [heading | _]}), do: Map.fetch!(@order, heading)
  defp section_index(_item), do: -1

  # ---- matching ----------------------------------------------------------------------------------

  defp match_scopes(before, after_set) do
    by_key =
      for b <- before,
          a = Enum.find(after_set, &(&1.key == b.key and &1.kind == b.kind)),
          into: %{},
          do: {b.key, a.key}

    taken = by_key |> Map.values() |> MapSet.new()
    left = Enum.reject(before, &Map.has_key?(by_key, &1.key))
    right = Enum.reject(after_set, &MapSet.member?(taken, &1.key))

    by_heading =
      for b <- left,
          [a] <- [Enum.filter(right, &(&1.kind == b.kind and &1.heading == b.heading))],
          [_b] <- [Enum.filter(left, &(&1.kind == b.kind and &1.heading == b.heading))],
          into: %{},
          do: {b.key, a.key}

    Map.merge(by_key, by_heading)
  end

  defp compared(scopes), do: for(scope <- scopes, item <- scope.items, not item.note, do: item)

  defp changes(before, after_set, scope_map) do
    headings = Map.new(before, &{&1.key, &1.heading})
    b_items = compared(before)
    a_items = compared(after_set)
    b_index = Map.new(b_items, &{{&1.kind, &1.key}, &1})
    a_index = Map.new(a_items, &{{&1.kind, &1.key}, &1})
    removed = Enum.reject(b_items, &Map.has_key?(a_index, {&1.kind, &1.key}))
    added = Enum.reject(a_items, &Map.has_key?(b_index, {&1.kind, &1.key}))

    # Units and managers first, so that what is under one renamed in code cancels too.
    {anchors, removed, added} = cancel(removed, added, scope_map, %{}, &(&1 in [:unit, :manager]))
    {anchors, removed, added} = cancel(removed, added, scope_map, anchors, fn _kind -> true end)

    {restated, removed, added, settled} =
      restated(b_items, a_items, removed, added, scope_map, anchors)

    added_keys = MapSet.new(added, &{&1.kind, &1.key})

    lines =
      Enum.flat_map(a_items, fn a ->
        id = {a.kind, a.key}
        same = restated[id]
        as_one = if same, do: pair(same.before, same.now, scope_map, anchors, headings), else: []

        own =
          cond do
            MapSet.member?(settled, id) -> []
            MapSet.member?(added_keys, id) -> [new_line(a)]
            b = b_index[id] -> pair(b, a, scope_map, anchors, headings)
            true -> []
          end

        as_one ++ own
      end)

    dropped =
      for b <- removed,
          scope = scope_map[b.scope],
          scope != nil,
          do: %{dropped_line(b) | scope: scope}

    Enum.group_by(lines ++ dropped, & &1.scope)
  end

  defp cancel(removed, added, scope_map, anchors, kind?) do
    {anchors, kept, added} =
      Enum.reduce(removed, {anchors, [], added}, fn r, {anchors, kept, added} ->
        index = kind?.(r.kind) && Enum.find_index(added, &cancels?(r, &1, scope_map, anchors))

        if is_integer(index),
          do:
            {Map.put(anchors, r.key, Enum.at(added, index).key), kept,
             List.delete_at(added, index)},
          else: {anchors, [r | kept], added}
      end)

    {anchors, Enum.reverse(kept), added}
  end

  defp cancels?(r, a, scope_map, anchors) do
    r.kind == a.kind and scope_map[r.scope] == a.scope and
      Map.get(anchors, r.anchor, r.anchor) == a.anchor and
      r.facts == a.facts
  end

  # The rules of one unit in the same words are one rule for a reader, who sees no id. So where the
  # words stand on both sides, they are compared as one, with all that they refuse: a decision's own
  # rule that is the unit's now, a rule renamed in code that refuses one decision more, one of two
  # decisions that no longer has the rule, two rules that swap their decisions. A rule still in
  # force is then never written as dropped. Answers the pairs by the kind and key of the first that
  # is there now, what is left of `removed` and `added`, and the kinds and keys of the rules these
  # pairs speak for: the schema lets a rule and its unit share an id, and a key alone would then
  # settle the unit too.
  defp restated(b_items, a_items, removed, added, scope_map, anchors) do
    was =
      Map.new(rules(b_items), fn rule ->
        anchor = Map.get(anchors, rule.anchor, rule.anchor)
        {rule.key, {scope_map[rule.scope], anchor, rule.facts["label"]}}
      end)

    now = Map.new(rules(a_items), &{&1.key, {&1.scope, &1.anchor, &1.facts["label"]}})
    left = MapSet.new(rules(removed ++ added), & &1.key)

    # A rule that keeps its id and has other words now, or another unit, went from these words:
    # its own line says so, and the words it left are not in force through it.
    before =
      b_items
      |> rules()
      |> Enum.filter(&(Map.get(now, &1.key, was[&1.key]) == was[&1.key]))
      |> Enum.group_by(&was[&1.key])

    here? = &(Map.get(was, &1.key, &2) == &2)

    # A rule that came to these words from others, or from another unit, has a line of its own too.
    # So it counts here only where a rule of the group went or is new: one that went may live on in
    # it.
    counted = fn same, went, came ->
      if Enum.any?(went ++ came, &MapSet.member?(left, &1.key)),
        do: came,
        else: Enum.filter(came, &here?.(&1, same))
    end

    groups =
      for {same, came} <- Enum.group_by(rules(a_items), &now[&1.key]),
          went = before[same],
          [_ | _] = came <- [counted.(same, went, came)],
          do: {same, went, came}

    pairs =
      Map.new(groups, fn {_same, went, came} ->
        {{:rule, hd(came).key}, %{before: one_rule(went), now: one_rule(came)}}
      end)

    settled =
      for {same, went, came} <- groups,
          rule <- went ++ came,
          here?.(rule, same),
          into: MapSet.new(),
          do: {:rule, rule.key}

    rest = fn items -> Enum.reject(items, &MapSet.member?(settled, {&1.kind, &1.key})) end
    {pairs, rest.(removed), rest.(added), settled}
  end

  defp rules(items), do: Enum.filter(items, &(&1.kind == :rule))

  defp one_rule([first | _] = rules) do
    refuses = rules |> Enum.flat_map(& &1.facts["refuses"]) |> Enum.uniq() |> Enum.sort()
    put_in(first.facts["refuses"], refuses)
  end

  # ---- a matched pair --------------------------------------------------------------------------

  defp pair(b, a, scope_map, anchors, headings) do
    moves =
      lines([
        scope_map[b.scope] != a.scope && "Moved here from #{headings[b.scope]}",
        (b.anchor != nil and Map.get(anchors, b.anchor, b.anchor) != a.anchor and
           b.where != a.where) &&
          "Moved from #{b.where}"
      ])

    {own, extra} =
      (Map.keys(b.facts) ++ Map.keys(a.facts))
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.reduce({[], []}, fn fact, {own, extra} ->
        old = b.facts[fact]
        new = a.facts[fact]

        cond do
          old == new -> {own, extra}
          fact == "rules" -> {own, extra ++ rule_lines(a, old || %{}, new || %{})}
          fact == "examples" -> {own, extra ++ example_lines(a, old || [], new || [])}
          fact == "order" -> {own, extra ++ order_lines(a, old || [], new || [])}
          fact == "label" and a.kind == :rule -> {own, extra ++ [reworded(a, old, new)]}
          true -> {own ++ phrases(fact, old, new), extra}
        end
      end)

    case own ++ moves do
      [] ->
        extra

      sub ->
        head = "#{cap(noun(a))} changed#{where(a)}: **#{summary(a)}**"
        [line(a, :own, head, sub, counted(a))] ++ extra
    end
  end

  defp phrases("label", old, _new), do: ["Was called #{old}"]
  defp phrases("text", old, _new), do: ["Was: #{old}"]

  # A promise that got a label, or lost it: what must happen stood in its text on the other side.
  defp phrases("course", nil, new), do: ["What must happen: #{new}"]
  defp phrases("course", _old, nil), do: []

  defp phrases(fact, _old, new) when is_map_key(@flags, fact) do
    {yes, no} = @flags[fact]
    [if(new, do: yes, else: no)]
  end

  defp phrases(fact, old, new) when (is_list(old) or is_list(new)) and fact not in @ordered do
    name = name(fact)
    added = (new || []) -- (old || [])
    gone = (old || []) -- (new || [])

    lines([
      added != [] && "#{name}, now also: #{Enum.join(added, "; ")}",
      gone != [] && "#{name}, no longer: #{Enum.join(gone, "; ")}"
    ])
  end

  defp phrases(fact, old, new), do: ["#{name(fact)} now: #{shown(new)} (was: #{shown(old)})"]

  defp shown(nil), do: "none"
  defp shown([]), do: "none"
  defp shown(list) when is_list(list), do: Enum.join(list, ", ")
  defp shown(text), do: to_string(text)

  defp name(fact), do: Map.get(@names, fact, String.replace(fact, "_", " "))

  defp rule_lines(a, old, new) do
    at = " (#{summary(a)})"
    gone = for {name, label} <- Enum.sort(old), not Map.has_key?(new, name), do: label
    came = for {name, label} <- Enum.sort(new), not Map.has_key?(old, name), do: label

    reworded =
      for {name, label} <- Enum.sort(new),
          Map.has_key?(old, name) and old[name] != label,
          do: line(a, :rules, "Rule reworded#{at}: #{label} — was: #{old[name]}", [], 1)

    # A rule renamed in code keeps its words, and is neither new nor dropped.
    for(label <- came -- gone, do: line(a, :rules, "New rule#{at}: #{label}", [], 1)) ++
      reworded ++
      for(label <- gone -- came, do: line(a, :rules, "Rule dropped#{at}: #{label}", [], 1))
  end

  defp reworded(a, old, new),
    do: line(a, :rules, "Rule reworded#{where(a)}: #{new} — was: #{old}", [], 1)

  defp example_lines(a, old, new) do
    at = " (#{summary(a)})"

    for(example <- new -- old, do: line(a, :examples, "New example#{at}: #{example}", [], 0)) ++
      for example <- old -- new, do: line(a, :examples, "Example dropped#{at}: #{example}", [], 0)
  end

  # The order of the stages, reported when one was added or the ones on both sides moved.
  defp order_lines(a, old, new) do
    both = Enum.filter(new, &(&1 in old))
    was = Enum.filter(old, &(&1 in new))

    if both != was or Enum.any?(new, &(&1 not in old)),
      do: [line(a, :stages, "Stages now in this order: #{Enum.join(new, ", ")}.", [], 0)],
      else: []
  end

  defp new_line(%Item{style: :para} = a),
    do:
      line(
        a,
        :own,
        "New #{noun(a)}: " <> Enum.join(Enum.filter([a.head | a.sub], &is_binary/1), " "),
        [],
        a.rules
      )

  defp new_line(a),
    do:
      line(
        a,
        :own,
        "New #{noun(a)}#{where(a)}: " <> named(a),
        a.sub,
        a.rules
      )

  defp dropped_line(b),
    do:
      line(
        b,
        :own,
        "#{cap(noun(b))} dropped#{where(b)}: #{summary(b)}",
        [],
        counted(b)
      )

  # What a line about `item` counts for among the rules: one for a rule or a promise, whatever
  # the line says of it, so that a reader who counts the lines finds the part's number.
  defp counted(%Item{kind: kind}) when kind in [:rule, :promise], do: 1
  defp counted(_item), do: 0

  # A line of a change: a bullet in the section of `section`, or of the item's kind for `:own`.
  defp line(%Item{} = item, section, head, sub, rules) do
    section = if section == :own, do: elem(@kinds[item.kind], 1), else: section

    %Item{
      kind: item.kind,
      key: item.key,
      scope: item.scope,
      path: [@sections[section]],
      head: head,
      sub: sub,
      rules: rules
    }
  end

  # ---- newly described ---------------------------------------------------------------------------

  # What `full` says that `pruned`, cut to what the earlier set knew, does not: a document, a
  # group or a late key the earlier set did not have.
  defp newly(pruned, full) do
    index = Map.new(compared(pruned), &{{&1.kind, &1.key}, &1})

    full
    |> compared()
    |> Enum.flat_map(&newly_line(&1, index[{&1.kind, &1.key}]))
    |> Enum.group_by(& &1.scope)
  end

  defp newly_line(item, nil) do
    text =
      if item.style == :para,
        do: Enum.join(Enum.filter([item.head | item.sub], &is_binary/1), " "),
        else: named(item)

    head = "#{cap(noun(item))}#{where(item)}: " <> text
    [line(item, :newly, head, sub_of(item), item.rules)]
  end

  defp newly_line(item, known) do
    facts =
      for {fact, value} <- Enum.sort(item.facts),
          empty?(known.facts[fact]),
          not empty?(value),
          do: {fact, value}

    if facts == [] do
      []
    else
      head = "#{cap(noun(item))}#{where(item)}: **#{summary(item)}**"
      rules = counted(item) + Enum.sum(for {"rules", value} <- facts, do: map_size(value))
      [line(item, :newly, head, Enum.flat_map(facts, &newly_fact/1), rules)]
    end
  end

  # One line for each rule, as the description writes them.
  defp newly_fact({"rules", rules}),
    do: for({_name, label} <- Enum.sort(rules), do: "Rule: #{label}")

  defp newly_fact({fact, value}), do: ["#{name(fact)}: #{newly_value(value)}"]

  defp sub_of(%Item{style: :para}), do: []
  defp sub_of(item), do: item.sub

  defp empty?(value), do: value in [nil, false, [], %{}]

  defp newly_value(list) when is_list(list), do: Enum.join(list, "; ")
  defp newly_value(true), do: "yes"
  defp newly_value(text), do: to_string(text)

  # ---- words ------------------------------------------------------------------------------------

  defp noun(%Item{kind: kind}), do: elem(@kinds[kind], 0)

  defp cap(text), do: String.upcase(String.first(text)) <> String.slice(text, 1..-1//1)

  defp where(%Item{where: nil}), do: ""
  defp where(%Item{where: where}), do: " (#{where})"

  defp summary(%Item{facts: %{"label" => label}}) when is_binary(label), do: label
  defp summary(%Item{facts: %{"text" => text}}) when is_binary(text), do: text
  defp summary(%Item{head: head}) when is_binary(head), do: String.replace(head, "**", "")
  defp summary(item), do: noun(item)

  # What a new item says, with its name. A manager's name is the heading above it in a description,
  # and a change writes no such heading.
  defp named(%Item{kind: :manager} = item), do: "**#{summary(item)}**. #{item.head}"
  defp named(item), do: item.head || "**#{summary(item)}**"

  defp lines(lines), do: Enum.filter(lines, &is_binary/1)
end
