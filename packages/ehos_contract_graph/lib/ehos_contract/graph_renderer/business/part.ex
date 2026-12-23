defmodule EhosContract.GraphRenderer.Business.Part do
  @moduledoc """
  One part of a business description, or of a change to one: Markdown that reads alone, and
  what a host needs to store it and send it on.

  `EhosContract.GraphRenderer.Business.document/2` and `EhosContract.GraphRenderer.Business.diff/3`
  return a list of parts. Each has these fields:

    * `:id`: 16 lowercase hexadecimal characters, the start of the SHA-256 of `:markdown`. The same
      Markdown always has the same id, in another application too: name a part by its application
      and its id. When two parts of one result have the same Markdown, the
      later one gets `-2`, the next `-3`, in the order of the list.
    * `:scope`: `:domain` for the application as a whole, `:context` for a bounded context,
      `:process` for a process module.
    * `:key`: the scope's key: the domain module's name, a context's node id, or a process's node
      id. A key is code; it is never in the Markdown.
    * `:heading`: the scope's name in the client's words: `"Overview"`, or the label of the context
      or the process.
    * `:index` and `:count`: the part's place among the parts of its scope, from 1, and how many
      parts the scope has. They are not in the Markdown, so a part that keeps its text keeps its
      id when the parts after it change.
    * `:markdown`: the text.
    * `:rules`: how many rules it holds, as the budget counts them. A promise counts as a rule. In
      a change, each line about a rule or a promise counts.
    * `:words`: how many words it defines; in a change, how many of its lines are about a word.
      The words it only uses, listed under "Words used here", do not count.
    * `:bytes`: `byte_size(markdown)`.
    * `:over_budget`: `true` when the part holds a single statement that alone is over the
      budget. No statement is dropped to make it fit; the list of the words it uses is.
  """

  @enforce_keys [
    :id,
    :scope,
    :key,
    :heading,
    :index,
    :count,
    :markdown,
    :rules,
    :words,
    :bytes,
    :over_budget
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t(),
          scope: :domain | :context | :process,
          key: String.t(),
          heading: String.t(),
          index: pos_integer(),
          count: pos_integer(),
          markdown: String.t(),
          rules: non_neg_integer(),
          words: non_neg_integer(),
          bytes: non_neg_integer(),
          over_budget: boolean()
        }
end
