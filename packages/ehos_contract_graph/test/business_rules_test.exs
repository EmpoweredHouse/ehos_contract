defmodule EhosContract.GraphRenderer.BusinessRulesTest do
  # The reader of a change has its lines, and no id (#807). It takes each line as a fact, and must
  # then know the rules that hold now. So these tests read the lines of the change between every two
  # small sets of rules, in which rules share words, take the words of another, and move.
  use ExUnit.Case, async: true

  alias EhosContract.GraphRenderer.Business

  @line ~r/^(New rule|Rule dropped|Rule reworded|Rule changed) \((.+?)\): \**(\w)\**(?: — was: (\w)(?: \((.+)\))?)?$/u

  @order ["Rule dropped", "Rule reworded", "Rule changed", "New rule"]

  test "the lines of a change lead from the rules of two units before to those now" do
    rules =
      for at <- ["Job", "Bay"], words <- ["A", "B"], refuses <- [[], ["Start"]] do
        {at, words, refuses}
      end

    assert_lead(sets([1, 2], rules))
  end

  test "the lines of a change lead from the rules of a question before to those now" do
    assert_lead(sets([1, 2], for(words <- ["A", "B", "C"], do: {"Open jobs", words, []})))
  end

  defp assert_lead(sets) do
    sets = for rules <- sets, do: {documents(rules), known(rules)}

    for {before, known} <- sets, {later, now} <- sets do
      parts = Business.diff(before, later, rules: 60, bytes: 24_000)
      assert {parts, read(parts, known)} == {parts, now}
    end
  end

  # Each way to give each of `ids` one of `rules`, or none.
  defp sets([], _rules), do: [[]]

  defp sets([id | ids], rules) do
    for others <- sets(ids, rules), rule <- [nil | rules] do
      if rule, do: [{id, rule} | others], else: others
    end
  end

  # What a reader knows of `rules`: each by where it is and its words, with the decisions it refuses.
  defp known(rules) do
    for {_id, {at, words, refuses}} <- rules, reduce: %{} do
      known -> Map.update(known, {at, words}, refuses, &Enum.uniq(&1 ++ refuses))
    end
  end

  # What it knows after the lines, or the first that cannot be true of what it knew. A rule can have
  # more than one line: what it was comes first, and then what it refuses now.
  defp read(parts, known) do
    parts
    |> Enum.flat_map(&tl(String.split(&1.markdown, "\n- ")))
    |> Enum.map(&String.split(String.trim(&1), "\n  - "))
    |> Enum.sort_by(fn [line | _under] ->
      Enum.find_index(@order, &String.starts_with?(line, &1))
    end)
    |> Enum.reduce_while(known, fn [line | under], known ->
      [_line, what, at, words | was] = Regex.run(@line, line)

      case follow(what, {at, words}, was, under, known) do
        :untrue -> {:halt, {:untrue, line, under}}
        known -> {:cont, known}
      end
    end)
  end

  defp follow("New rule", rule, [], under, known) when not is_map_key(known, rule) do
    Map.put(known, rule, for("Refuses: " <> names <- under, do: String.trim(names, ".")))
  end

  defp follow("Rule dropped", rule, [], [], known) when is_map_key(known, rule),
    do: Map.delete(known, rule)

  defp follow("Rule reworded", {at, _words} = rule, [was | from], [], known),
    do: move(known, {List.first(from) || at, was}, rule)

  defp follow("Rule changed", {_at, words} = rule, [], under, known) do
    {moved, refuses} = Enum.split_with(under, &(&1 =~ "Moved from "))

    known =
      Enum.reduce(moved, known, fn "Moved from " <> at, known ->
        move(known, {at, words}, rule)
      end)

    case {refuses, known} do
      {[], %{^rule => _refuses}} -> known
      {["Refuses, now also: " <> name], %{^rule => []}} -> %{known | rule => [name]}
      {["Refuses, no longer: " <> name], %{^rule => [name]}} -> %{known | rule => []}
      _untrue -> :untrue
    end
  end

  defp follow(_what, _rule, _was, _under, _known), do: :untrue

  defp move(known, from, to) do
    case Map.pop(known, from) do
      {nil, _known} -> :untrue
      {refuses, known} -> Map.update(known, to, refuses, &Enum.uniq(&1 ++ refuses))
    end
  end

  # One contract with two units, a decision and a question, and `rules` under them.
  defp documents(rules) do
    under = %{"Job" => "unit:job", "Bay" => "unit:bay", "Open jobs" => "query:open_jobs"}
    node = &Map.merge(%{"id" => &1, "name" => &1, "label" => &2}, &3)
    document = &Map.merge(%{"schema" => "ehos_contract.graph.v1", "domain" => "Shop"}, &1)

    [
      document.(%{
        "kind" => "domain",
        "nodes" => %{"context" => [node.("context:shop", "Shop", %{})]}
      }),
      document.(%{
        "kind" => "contract",
        "contract" => "shop",
        "context" => "context:shop",
        "nodes" => %{
          "unit" => [node.("unit:job", "Job", %{}), node.("unit:bay", "Bay", %{})],
          "command" => [node.("command:start", "Start", %{"unit" => "unit:job"})],
          "query" => [node.("query:open_jobs", "Open jobs", %{})],
          "invariant" =>
            for({id, {at, words, _}} <- rules, do: node.("#{id}", words, %{"of" => under[at]}))
        },
        "relations" => %{
          "refused_on" =>
            for {id, {_, _, ["Start"]}} <- rules do
              %{"id" => "refused_on:#{id}", "from" => "command:start", "to" => "#{id}"}
            end
        }
      })
    ]
  end
end
