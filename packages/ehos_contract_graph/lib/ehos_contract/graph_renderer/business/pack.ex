defmodule EhosContract.GraphRenderer.Business.Pack do
  # Scopes written as Markdown and cut into parts within a budget (#807).
  #
  # Each part starts with its scope's header, an H1 and one sentence, and the headings above its
  # first item, so it reads alone. Items go into a part in order until the next would break the
  # budget's bytes or rules (greedy), and an item is never cut: one that alone is over the budget
  # is a part of its own, marked. Greedy keeps every part before the first changed item, and its
  # id, when a scope changes.
  @moduledoc false

  alias EhosContract.GraphRenderer.Business.Items.{Item, Scope}
  alias EhosContract.GraphRenderer.Business.Part

  @doc "The parts of `scopes` within `budget`, in order, each with its id."
  @spec parts([Scope.t()], keyword()) :: [Part.t()]
  def parts(scopes, budget) do
    scopes
    |> Enum.flat_map(&scope_parts(&1, budget))
    |> ids()
  end

  defp scope_parts(%Scope{} = scope, budget) do
    groups = scope.items |> Enum.filter(&printed?/1) |> pack(header(scope), budget)
    count = length(groups)

    for {group, index} <- Enum.with_index(groups, 1) do
      markdown = render(scope, group)
      rules = group |> Enum.map(& &1.rules) |> Enum.sum()
      over? = byte_size(markdown) > budget[:bytes] or rules > budget[:rules]

      {scope, index, count, markdown, rules, match?([_one], group) and over?}
    end
  end

  defp pack(items, header, budget) do
    start = fn item -> {[item], byte_size(header) + size(nil, item), item.rules} end

    {done, current} =
      Enum.reduce(items, {[], nil}, fn
        item, {done, nil} ->
          {done, start.(item)}

        item, {done, {[previous | _] = group, bytes, rules}} ->
          cost = size(previous, item)

          if bytes + cost <= budget[:bytes] and rules + item.rules <= budget[:rules],
            do: {done, {[item | group], bytes + cost, rules + item.rules}},
            else: {[Enum.reverse(group) | done], start.(item)}
      end)

    case current do
      nil -> Enum.reverse(done)
      {group, _bytes, _rules} -> Enum.reverse([Enum.reverse(group) | done])
    end
  end

  defp render(scope, items) do
    {pieces, _previous} = Enum.map_reduce(items, nil, &{piece(&2, &1), &1})
    IO.iodata_to_binary([header(scope) | pieces])
  end

  defp header(%Scope{} = scope), do: "# #{scope.title || scope.heading}\n\n#{scope.frame}\n"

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
      Enum.map_reduce(parts, %{}, fn {scope, index, count, markdown, rules, over?}, seen ->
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
          bytes: byte_size(markdown),
          over_budget: over?
        }

        {part, Map.put(seen, hash, n)}
      end)

    parts
  end
end
