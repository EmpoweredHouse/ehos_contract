defmodule EhosContract.GraphRenderer.Business.Compare do
  # What changed for the business between two sets' scopes, as scopes of change lines that
  # `Pack` writes like a description (#807).
  #
  # Items are matched by kind and key, and a key is a node's id. A reader sees no id: what has one
  # name in one place is one statement to it. So the items left are matched by their name in their
  # place (`renamed/3`), and an id renamed in code gives nothing. Rules are matched by their words,
  # and an id only says where words that are gone went (`became/2`). A scope is matched by its key,
  # then by a heading unique on both sides. Notes (a document missing, calculations not described)
  # are never compared.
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
        changed(%{scope | words: []}, sort([item | Map.get(changes, scope.key, [])]))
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
    contracts = for %{contract: name} = a <- a_items, name != nil, into: %{}, do: {name, a.scope}

    match = %{scopes: scope_map, headings: headings, contracts: contracts, renamed: %{}}
    gone = only(b_items, a_index)
    match = renamed(gone, only(a_items, b_index), match)
    was = for {old, new} <- match.renamed, into: b_index, do: {new, b_index[old]}
    match = Map.put(match, :was, was)
    {rules, dropped_rules} = rules(b_items, a_items, match)

    lines =
      Enum.flat_map(a_items, fn a ->
        cond do
          a.kind == :rule -> Map.get(rules, a.key, [])
          b = was[{a.kind, a.key}] -> pair(b, a, match)
          true -> [new_line(a)]
        end
      end)

    removed = Enum.reject(gone, &is_map_key(match.renamed, {&1.kind, &1.key}))

    # Told where it stood, as another one of its name can be where its contract is now. What went
    # with its scope and its contract has no line: the scope has one. A contract can be there and
    # state nothing.
    there = Enum.flat_map(after_set, & &1.contracts)

    dropped =
      for b <- dropped_rules ++ removed,
          match.scopes[b.scope] || b.contract in there,
          do: %{dropped_line(b) | scope: Map.get(match.scopes, b.scope, b.scope)}

    Enum.group_by(lines ++ dropped, & &1.scope)
  end

  # The items with no such id in the other set. Rules are matched in `rules/3`.
  defp only(items, index),
    do: Enum.reject(items, &(&1.kind == :rule or Map.has_key?(index, {&1.kind, &1.key})))

  # Finds what got another id in code: it has the same name in the same place. That is the unit or
  # process manager it is under. Of what is under none, it is the scope where it stood, as a reader
  # finds it there again, and then the scope where its contract is now. In each place, one that
  # states the same is taken first. Returns `match` with the new ids by the old ones.
  defp renamed(gone, new, match) do
    {above, under} = Enum.split_with(gone, &(&1.anchor == nil))

    places = [
      {above, fn b, match -> match.scopes[b.scope] end},
      {above, fn b, match -> match.contracts[b.contract] end},
      {under, &above/2}
    ]

    for {gone, place} <- places, name <- [& &1.facts, &summary/1], reduce: match do
      match -> %{match | renamed: Map.merge(match.renamed, pairs(gone, new, place, name, match))}
    end
  end

  defp pairs(gone, new, place, name, match) do
    found = MapSet.new(match.renamed, &elem(&1, 1))

    came =
      new
      |> Enum.reject(&MapSet.member?(found, {&1.kind, &1.key}))
      |> Enum.group_by(&{&1.kind, &1.anchor || &1.scope, name.(&1)}, &{&1.kind, &1.key})

    went =
      gone
      |> Enum.reject(&is_map_key(match.renamed, {&1.kind, &1.key}))
      |> Enum.group_by(&{&1.kind, place.(&1, match), name.(&1)}, &{&1.kind, &1.key})

    for {same, old} <- went, pair <- Enum.zip(old, Map.get(came, same, [])), into: %{}, do: pair
  end

  # The unit or process manager that `b` was under, by its id now.
  defp above(b, match), do: Map.get(match.renamed, b.anchor, b.anchor)

  # The unit or process manager that `b` was under, when it is under another one now. A reader sees no
  # move between two that had one name.
  defp left(b, a, match) do
    moved? = b.anchor != nil and above(b, match) != a.anchor
    had = if other = match.was[a.anchor], do: summary(other)
    if moved? and had != b.where, do: b.where
  end

  # ---- rules -------------------------------------------------------------------------------------

  # What became of the words of rules, from `{id, words}` before and now: the words that are gone, by
  # the words they became, and under `nil` those that were dropped. A reader sees no id, so rules in
  # the same words are one rule, and words that are still there are not gone. Only for words that are
  # gone does an id say more: they went where a rule that had them is now. So each is told in one
  # place, and another rule that had them is new.
  defp became(before, now) do
    {there, in_force} = {Map.new(now), MapSet.new(now, &elem(&1, 1))}
    gone = Enum.reject(before, fn {_id, words} -> MapSet.member?(in_force, words) end)
    # Of two rules of one question with one name, the first went where that name is now.
    named = Enum.uniq_by(gone, &elem(&1, 0))
    went = for {id, words} <- named, to = there[id], into: %{}, do: {words, to}
    gone |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.group_by(&went[&1])
  end

  # The rules of units: the lines of those that are there now, by the first rule in the same words of
  # one unit, and those that were dropped.
  defp rules(b_items, a_items, match) do
    before = for %{kind: :rule} = b <- b_items, do: {{above(b, match), b.facts["label"]}, b}
    now = for %{kind: :rule} = a <- a_items, do: {{a.anchor, a.facts["label"]}, a}
    ids = &for {words, rule} <- &1, do: {rule.key, words}
    became = became(ids.(before), ids.(now))
    was = one_by_words(before)

    lines =
      Map.new(one_by_words(now), fn {words, rule} ->
        known = for old <- [words | Map.get(became, words, [])], known = was[old], do: known
        {rule.key, rule_changes(known, rule, match)}
      end)

    {lines, Enum.map(Map.get(became, nil, []), &was[&1])}
  end

  defp one_by_words(rules) do
    rules
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {words, rules} -> {words, one_rule(rules)} end)
  end

  defp one_rule([first | _] = rules) do
    refuses = rules |> Enum.flat_map(& &1.facts["refuses"]) |> Enum.uniq() |> Enum.sort()
    sub = rules |> Enum.flat_map(& &1.sub) |> Enum.uniq()
    %{first | facts: %{first.facts | "refuses" => refuses}, sub: sub}
  end

  # A rule is new, or `known` are the rules that it was, in its words or in others. What it refuses is
  # compared once, with all that those refused. Words that a rule had in another unit are written with
  # that unit, as the one it is in now can have a rule in those words.
  defp rule_changes([], rule, _match), do: [new_line(rule)]

  defp rule_changes(known, %{facts: %{"label" => words}} = rule, match) do
    {same, others} = Enum.split_with(known, &(&1.facts["label"] == words))
    refuses = phrases("refuses", one_rule(known).facts["refuses"], rule.facts["refuses"])
    here = Enum.flat_map(others, &moves(&1, rule, nil, match))
    moves = Enum.flat_map(same, &moves(&1, rule, left(&1, rule, match), match))

    reworded =
      for %{facts: %{"label" => old}} = b <- others do
        if unit = left(b, rule, match), do: "#{old} (#{unit})", else: old
      end

    changed_line(rule, refuses ++ Enum.uniq(here ++ moves)) ++
      Enum.map(
        reworded,
        &line(rule, :rules, "Rule reworded#{where(rule)}: #{words} — was: #{&1}", [], 1)
      )
  end

  # ---- a matched pair --------------------------------------------------------------------------

  defp pair(b, a, match) do
    {own, extra} =
      (Map.keys(b.facts) ++ Map.keys(a.facts))
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.reduce({[], []}, fn fact, {own, extra} ->
        old = b.facts[fact]
        new = a.facts[fact]

        cond do
          old == new -> {own, extra}
          fact == "rules" -> {own, extra ++ rule_lines(a, old || [], new || [])}
          fact == "examples" -> {own, extra ++ example_lines(a, old || [], new || [])}
          fact == "order" -> {own, extra ++ order_lines(a, old || [], new || [])}
          true -> {own ++ phrases(fact, old, new), extra}
        end
      end)

    changed_line(a, own ++ moves(b, a, left(b, a, match), match)) ++ extra
  end

  defp moves(b, a, left, match) do
    lines([
      match.scopes[b.scope] != a.scope && "Moved here from #{match.headings[b.scope]}",
      left && "Moved from #{left}"
    ])
  end

  defp changed_line(_a, []), do: []

  defp changed_line(a, sub) do
    head = "#{cap(noun(a))} changed#{where(a)}: **#{summary(a)}**"
    [line(a, :own, head, sub, counted(a))]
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

  # The rules of a question, a reaction, a value and the like, as `{name, words}`.
  defp rule_lines(a, old, new) do
    at = " (#{summary(a)})"
    became = became(old, new)
    now = new |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    came = (now -- Enum.map(old, &elem(&1, 1))) -- Map.keys(became)

    texts =
      for(rule <- came, do: "New rule#{at}: #{rule}") ++
        for(
          rule <- now,
          was <- Map.get(became, rule, []),
          do: "Rule reworded#{at}: #{rule} — was: #{was}"
        ) ++
        for rule <- Map.get(became, nil, []), do: "Rule dropped#{at}: #{rule}"

    Enum.map(texts, &line(a, :rules, &1, [], 1))
  end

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
      rules = counted(item) + Enum.sum(for {"rules", value} <- facts, do: length(value))
      [line(item, :newly, head, Enum.flat_map(facts, &newly_fact/1), rules)]
    end
  end

  # One line for each rule, as the description writes them.
  defp newly_fact({"rules", rules}),
    do: for({_name, label} <- rules, do: "Rule: #{label}")

  defp newly_fact({fact, value}), do: ["#{name(fact)}: #{newly_value(value)}"]

  defp sub_of(%Item{style: :para}), do: []
  defp sub_of(item), do: item.sub

  defp empty?(value), do: value in [nil, false, []]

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
