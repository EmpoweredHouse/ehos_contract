defmodule EhosContract.GraphRenderer.Business do
  # A business description from the graph documents (#807).
  @moduledoc """
  Writes an application's `graph.v1` documents as a description of its business, in parts a
  reader can take one at a time, and writes what changed for the business between two sets of
  them.

  A host that keeps an application's graph documents uses it to hand a reader the business:
  a person, or a language model that reads one part per call. The description says what an
  owner of the business would say. It covers:

    * the contexts and their words;
    * who acts, and what each answers for;
    * the decisions, and who makes them;
    * the rules, each on a line of its own, and the decisions they refuse;
    * the states, and what happens by itself;
    * the questions the application answers, its calculations and processes;
    * the scenarios' titles, as examples.

  It says nothing of the code: no id, module, field or `source`, no delivery, no seed.

      parts = EhosContract.GraphRenderer.Business.document(documents, rules: 60, bytes: 24_000)
      changes = EhosContract.GraphRenderer.Business.diff(previous, documents, rules: 60, bytes: 24_000)

  ## Parts

  A part is an `EhosContract.GraphRenderer.Business.Part`: Markdown and an id. The parts are, in
  this order:

    * the overview of the application;
    * each bounded context, in the domain document's order;
    * each process module.

  A scope over the budget is cut into parts, in order, each as full as the budget allows, and
  each part repeats its scope's header and the headings above its first statement, so it reads
  alone. A part's id is a hash of its Markdown: the same text always has the same id. When a
  statement changes, the parts of its scope before it keep their ids; only the last of them can
  change too, when what follows it got shorter and now fits in it.

  A part that uses a word of its scope and does not define it ends with the word and its
  translations, under "Words used here", so that a reader who takes one part at a time names a
  thing as the client does. A word without a translation is not listed. The overview and a
  process use the words of every context. An inflected form of a word counts as a use of it:
  that is a guess from the letters, and it needs spaces between words. A word in the title of a
  part does not count, nor in a description the title of an example, nor in a change the line that
  is about the word itself. The list takes half of the budget's bytes at most, and a
  word that does not fit is left out. When a translation changes, each part that lists the word
  gets a new id.

  A part also says how many rules it holds (`:rules`) and how many words it defines (`:words`),
  so that a reader can check that it took them all.

  ## The budget

  `[rules: pos_integer(), bytes: pos_integer()]`: the most rule statements, and the most bytes
  of Markdown, in one part. Both are required. A single statement over the budget is a part of
  its own, marked `over_budget: true`; no statement is dropped.

  ## Whose text it is

  The text is the application's own. Labels, definitions and descriptions are written as the
  documents have them, each on one line, and Markdown or HTML in them is not escaped. A host
  that shows a part to a person turns raw HTML and remote images off, and allows only web links.
  A host that gives a part to a language model gives it as data, not as instructions. A host
  that does not trust an application checks its documents against
  `EhosContract.GraphRenderer.schema_path/0` first, and limits their size. A document that breaks
  the schema can raise another error than those that `document/2` names, with a text of the
  document in its message.

  ## The diff

  `diff/3` compares two sets of the same application by node id, then by name, and rules by their
  words, and writes, per scope, what changed:

    * rules new, dropped or reworded, and the decisions each refuses now or no longer;
    * decisions new, dropped or changed, with who makes them now;
    * states and moves between them;
    * then words, roles, reactions, questions, calculations, stages and promises, external
      systems and contexts;
    * the examples, last.

  A statement that is dropped is written in the scope where it stood. When that scope is gone too,
  it is written only if its contract is in another context now. A rule of a unit is a statement of
  its own. Any other rule, and each example, is written with what it belongs to, where that is now.

  It returns `[]` when nothing changed for the business. These are not business:

    * a version or a digest;
    * a `source`;
    * a field's name or type;
    * delivery;
    * the order of documents or keys;
    * an id renamed in code with the same words, except the id of a domain service, which holds
      the name of its contract: its calculations are then written as dropped and as new;
    * a label or a description only wrapped on other lines.

  Neither is a document's shape, which depends on the engine that wrote it and on the schema it
  was pruned to. A node kind, a relation type or a scenario group a document lacks is unknown
  there, not empty. So is a domain service whose functions a schema that does not know them
  pruned away, and a contract or process module the domain document names but the set lacks. A
  key `graph.v1` gained after its first bundle is unknown when no node of its kind in the whole
  set carries it, as one engine writes all documents of a set. What is unknown in the later set
  is not reported. What was unknown in the earlier set and is known in the later one is written
  under "Newly described", since it need not be new. A document is found in the other set by the
  name of its contract or process module in code. When that changes too, a kind, a type or a
  group that one of the two lacks is written as a change.

  A domain service's functions may be nested in it or be nodes of their own,
  `domain_service_function` and `domain_service_rule`. Both shapes read the same.
  """

  alias EhosContract.GraphRenderer.Business.{Compare, Items, Pack, Part, Set, Shape}

  @typedoc "The most rule statements, and the most bytes of Markdown, in one part."
  @type budget :: [rules: pos_integer(), bytes: pos_integer()]

  @doc """
  The business description of an application, from its `graph.v1` documents, in parts within
  `budget`.

  `documents` are the decoded documents (string keys) of one application: exactly one domain
  document, and the documents of its contracts and process modules, in any order. A contract or
  process module the domain document names but `documents` lack is said to be not described.

      parts = EhosContract.GraphRenderer.Business.document(documents, rules: 60, bytes: 24_000)
      Enum.map(parts, &{&1.id, &1.heading})

  Raises `ArgumentError`, naming what is wrong, on these:

    * no domain document, or two;
    * a document whose `domain` is not the domain document's;
    * two documents of one contract or process module;
    * a document that has two nodes or relations of one id;
    * a set with two statements of one kind that have one id;
    * a context that defines one word twice, or a domain service with two calculations of one
      name;
    * a document of a schema other than `ehos_contract.graph.v1`;
    * a budget without a positive `rules` and `bytes`.
  """
  @spec document([map()], budget()) :: [Part.t()]
  def document(documents, budget) do
    budget = budget!(budget)

    documents
    |> Set.new!()
    |> Shape.normalize()
    |> Items.scopes()
    |> Pack.parts(budget)
  end

  @doc """
  What changed for the business from `before` to `after_documents`, two sets of `graph.v1`
  documents of the same application, in parts within `budget`; `[]` when nothing did.

  `before` is the set the reader was given last. Each set is read as `document/2` reads it. A part
  is written like a part of the description, with the scope's heading followed by "what changed",
  and its id is a hash of its Markdown in the same way.

      EhosContract.GraphRenderer.Business.diff(documents, documents, rules: 60, bytes: 24_000)
      #=> []

  Raises `ArgumentError` as `document/2` does, and when the two sets are of different domains.
  """
  @spec diff([map()], [map()], budget()) :: [Part.t()]
  def diff(before, after_documents, budget) do
    budget = budget!(budget)
    before = before |> Set.new!() |> Shape.normalize()
    full = after_documents |> Set.new!() |> Shape.normalize()

    if before.domain["domain"] != full.domain["domain"] do
      raise ArgumentError,
            "the two sets are of different domains, #{Set.shown(before.domain["domain"])} and " <>
              "#{Set.shown(full.domain["domain"])}"
    end

    # Read whole as well: the cut can take out the second of two statements of one id.
    _refused = Items.scopes(before)
    {before, after_set} = Shape.common(before, full)

    before
    |> Items.scopes()
    |> Compare.scopes(Items.scopes(after_set), Items.scopes(full))
    |> Pack.parts(budget)
  end

  defp budget!(budget) do
    with true <- Keyword.keyword?(budget),
         rules when is_integer(rules) and rules > 0 <- budget[:rules],
         bytes when is_integer(bytes) and bytes > 0 <- budget[:bytes] do
      [rules: rules, bytes: bytes]
    else
      _invalid ->
        raise ArgumentError,
              "a budget is [rules: pos_integer, bytes: pos_integer], got: #{got(budget)}"
    end
  end

  defp got(budget) do
    if Keyword.keyword?(budget),
      do: "rules: #{Set.shown(budget[:rules])}, bytes: #{Set.shown(budget[:bytes])}",
      else: Set.shown(budget)
  end
end
