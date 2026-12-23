defmodule EhosContract.GraphRenderer.Business.Gloss do
  # Which of a scope's words a statement uses (#807), so that a part can carry those it uses and
  # does not define.
  #
  # A statement uses a word when the words of the term stand in it side by side, each in the form
  # the term has or in an inflected one. An inflected form is a guess from the letters: the two
  # share their start (three letters at least, and six tenths of the term's word), and neither
  # goes on for more than three letters after it. A word of up to four letters must stand whole
  # at the start. The guess knows no language. It takes "dętkę" for "Dętka" and "jobs" for "Job".
  # It misses a form that changes its stem ("zjeżdża" for "Zjazd"), and it takes a word for
  # another that starts alike ("rowek" for "Rower"). A miss leaves a part without a line it could
  # have had; a wrong match adds a line the part does not need.
  @moduledoc false

  # A word of a text, cut into its letters, and how many they are.
  @typep token :: {[String.grapheme()], non_neg_integer()}

  @typedoc "A scope's words, each by its key with the tokens of its term."
  @type index :: [{key :: term(), [token()]}]

  @doc "The index of `words`, which `used/2` reads for each statement of their scope."
  @spec index([%{key: term(), text: String.t()}]) :: index()
  def index(words),
    do: for(word <- words, term = tokens(word.text), term != [], do: {word.key, term})

  @doc "The keys of the words in `index` that `lines` use."
  @spec used(index(), [String.t()]) :: MapSet.t()
  def used([], _lines), do: MapSet.new()

  def used(index, lines) do
    said = Enum.map(lines, &tokens/1)

    for {key, term} <- index, Enum.any?(said, &within?(term, &1)), into: MapSet.new(), do: key
  end

  defp tokens(text) do
    for word <- text |> String.downcase() |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true) do
      letters = String.graphemes(word)
      {letters, length(letters)}
    end
  end

  # Whether `term` stands in the line, its words side by side.
  defp within?(_term, []), do: false
  defp within?(term, [_ | rest] = line), do: starts?(term, line) or within?(term, rest)

  defp starts?([], _line), do: true
  defp starts?(_term, []), do: false
  defp starts?([word | term], [token | line]), do: form?(token, word) and starts?(term, line)

  defp form?({token, token_length}, {word, word_length}) do
    shared = shared(token, word)

    shared >= least(word_length) and word_length - shared <= 3 and token_length - shared <= 3
  end

  # The letters a form must share with a word of `length` letters.
  defp least(length) when length <= 4, do: length
  defp least(length), do: max(3, div(length * 3 + 4, 5))

  defp shared([same | left], [same | right]), do: 1 + shared(left, right)
  defp shared(_left, _right), do: 0
end
