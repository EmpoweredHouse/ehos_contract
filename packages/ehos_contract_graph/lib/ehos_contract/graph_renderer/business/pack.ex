defmodule EhosContract.GraphRenderer.Business.Pack do
  # Scopes written as Markdown and cut into parts within a budget (#807).
  #
  # Each part starts with its scope's header, an H1 and one sentence, and the headings above its
  # first item, so it reads alone. Items go into a part in order until the next would break the
  # budget's bytes or rules (greedy), and an item is never cut: one that alone is over the budget
  # is a part of its own, marked. Greedy keeps the parts before the first changed item, and their
  # ids, when a scope changes; but the last of them can change, when the changed item now fits
  # in it.
  #
  # A part reads alone only with its words. So a part ends with the words of its scope that its
  # statements use and that it does not define itself, each with its translations.
  # The list is last, so that no statement without a heading reads as part of it, and it counts
  # in the budget's bytes. It takes half of them at most, and no more than the statements leave: a
  # list repeated in each part must not be what a description is made of, and a word left out
  # costs a reader less than a part over the budget.
  @moduledoc false

  alias EhosContract.GraphRenderer.Business.Gloss
  alias EhosContract.GraphRenderer.Business.Items.{Item, Scope}
  alias EhosContract.GraphRenderer.Business.Part

  @words_used "\n## Words used here\n\nThese words are defined in another part of this description.\n\n"

  @doc "The parts of `scopes` within `budget`, in order, each with its id."
  @spec parts([Scope.t()], keyword()) :: [Part.t()]
  def parts(scopes, budget) do
    scopes
    |> Enum.flat_map(&scope_parts(&1, budget))
    |> ids()
  end

  defp scope_parts(%Scope{} = scope, budget) do
    glossary = Gloss.index(scope.words)
    words = Map.new(scope.words, &{&1.key, &1.sub})

    groups =
      scope.items
      |> Enum.filter(&printed?/1)
      |> Enum.map(&{&1, used(&1, glossary), defined(&1, words)})
      |> pack(scope, budget)

    count = length(groups)

    for {group, index} <- Enum.with_index(groups, 1) do
      markdown = render(scope, group, budget)
      words = Enum.count(group.items, &(&1.kind == :term))
      over? = byte_size(markdown) > budget[:bytes] or group.rules > budget[:rules]

      {scope, index, count, markdown, group.rules, words, match?([_one], group.items) and over?}
    end
  end

  # A group is a part to be: its items, the last first, the bytes of its header and items, its
  # rules, and the words its items use and define.
  defp pack(entries, scope, budget) do
    {done, last} =
      Enum.reduce(entries, {[], nil}, fn
        entry, {done, nil} ->
          {done, start(scope, entry)}

        entry, {done, group} ->
          grown = grow(group, entry)

          if fits?(grown, scope, budget),
            do: {done, grown},
            else: {[group | done], start(scope, entry)}
      end)

    for group <- Enum.reverse(List.wrap(last) ++ done),
        do: %{group | items: Enum.reverse(group.items)}
  end

  defp start(scope, {item, used, defined}) do
    bytes = byte_size(header(scope)) + size(nil, item)
    %{items: [item], bytes: bytes, rules: item.rules, used: used, defined: defined}
  end

  defp grow(%{items: [previous | _]} = group, {item, used, defined}) do
    %{
      items: [item | group.items],
      bytes: group.bytes + size(previous, item),
      rules: group.rules + item.rules,
      used: MapSet.union(group.used, used),
      defined: MapSet.union(group.defined, defined)
    }
  end

  defp fits?(group, scope, budget) do
    list = scope |> words_used(group, half(budget)) |> IO.iodata_length()
    group.bytes + list <= budget[:bytes] and group.rules <= budget[:rules]
  end

  defp render(scope, group, budget) do
    {pieces, _previous} = Enum.map_reduce(group.items, nil, &{piece(&2, &1), &1})
    room = min(half(budget), budget[:bytes] - group.bytes)
    IO.iodata_to_binary([header(scope), pieces, words_used(scope, group, room)])
  end

  defp half(budget), do: div(budget[:bytes], 2)

  defp header(%Scope{} = scope), do: "# #{scope.title || scope.heading}\n\n#{scope.frame}\n"

  # The words of the scope that the group uses and does not define, in the scope's order, each
  # that fits in what is left of `room` bytes; nothing when there is none.
  defp words_used(%Scope{words: words}, group, room) do
    keys = MapSet.difference(group.used, group.defined)

    {lines, _room} =
      for word <- words,
          MapSet.member?(keys, word.key),
          reduce: {[], room - byte_size(@words_used)} do
        {lines, room} ->
          line = ["- ", word.head, "\n" | Enum.map(word.sub, &["  - ", &1, "\n"])]
          size = IO.iodata_length(line)
          if size <= room, do: {[line | lines], room - size}, else: {lines, room}
      end

    if lines == [], do: [], else: [@words_used | Enum.reverse(lines)]
  end

  # The words an item uses. A line about a word does not use that word.
  defp used(%Item{kind: :term, key: key} = item, glossary),
    do: glossary |> Gloss.used(said(item)) |> MapSet.delete(key)

  defp used(item, glossary), do: Gloss.used(glossary, said(item))

  # What an item says, for the words it uses: its headings and its lines. A description leaves out
  # its examples, the titles of test cases. A change does not: there an example is an item, whose
  # line says what is new.
  defp said(%Item{path: path, head: head, sub: sub}) do
    Enum.filter(
      path ++ [head | sub],
      &(is_binary(&1) and not String.starts_with?(&1, "Examples: "))
    )
  end

  # The word an item defines: the one it is about, when it writes the word's translations too. A
  # line that says what is new in a word does not.
  defp defined(%Item{kind: :term, key: key, sub: sub}, words),
    do: if(Map.get(words, key, []) -- sub == [], do: MapSet.new([key]), else: MapSet.new())

  defp defined(_item, _words), do: MapSet.new()

  defp size(previous, item), do: IO.iodata_length(piece(previous, item))

  # An item after `previous`: the headings of its path that `previous` did not print, a blank
  # line unless it continues a list, and its lines.
  defp piece(previous, %Item{} = item) do
    shared = if previous, do: shared(previous.path, item.path), else: 0
    headings = Enum.drop(item.path, shared)

    continues? =
      headings == [] and previous != nil and previous.style == :bullet and item.style == :bullet

    [
      Enum.map(headings, &["\n", &1, "\n"]),
      if(continues?, do: [], else: "\n"),
      Enum.map(lines(item), &[&1, "\n"])
    ]
  end

  defp shared([same | left], [same | right]), do: 1 + shared(left, right)
  defp shared(_left, _right), do: 0

  defp lines(%Item{style: :para} = item), do: item |> texts() |> Enum.intersperse("")
  defp lines(%Item{head: head, sub: sub}), do: ["- " <> head | Enum.map(sub, &("  - " <> &1))]

  defp texts(%Item{head: head, sub: sub}), do: Enum.filter([head | sub], &is_binary/1)

  defp printed?(%Item{style: :para} = item), do: texts(item) != []
  defp printed?(%Item{head: head}), do: is_binary(head)

  defp ids(parts) do
    {parts, _seen} =
      Enum.map_reduce(parts, %{}, fn {scope, index, count, markdown, rules, words, over?}, seen ->
        hash =
          :sha256 |> :crypto.hash(markdown) |> Base.encode16(case: :lower) |> binary_part(0, 16)

        n = Map.get(seen, hash, 0) + 1

        part = %Part{
          id: if(n == 1, do: hash, else: "#{hash}-#{n}"),
          scope: scope.kind,
          key: scope.key,
          heading: scope.heading,
          index: index,
          count: count,
          markdown: markdown,
          rules: rules,
          words: words,
          bytes: byte_size(markdown),
          over_budget: over?
        }

        {part, Map.put(seen, hash, n)}
      end)

    parts
  end
end
