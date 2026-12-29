defmodule EhosContract.EiExport.Document do
  @moduledoc """
  The export document, `ehos.ei_export/v1`: what of an application's read models leaves
  for EHOS's reader, and how, as the read models' and the domain's `ei:` marks decide it.
  EHOS reads it with a deployment, to know which read models it may read, what each field
  is, and which values it sends on as pseudonyms. `mix ehos_contract.ei_export` writes it.

      %{
        "schema" => "ehos.ei_export/v1",
        "application" => "lending",
        "entities" => [
          %{"name" => "member", "label" => "Member", "person" => true, "subject" => "member"}
        ],
        "views" => [
          %{
            "name" => "member_directory",
            "contract" => "lending.membership",
            "read_model" => "member_directory",
            "label" => "Member directory",
            "context" => "membership",
            "exportable" => true,
            "because" => nil,
            "document" => false,
            "title" => nil,
            "date" => nil,
            "medium" => nil,
            "key" => ["membership_id"],
            "format" => "3f2a9c41d0e7",
            "fields" => [
              %{
                "name" => "member_id",
                "label" => "Member",
                "exit" => "pseudonym",
                "personal_allowed" => false,
                "schema" => %{"type" => "string", "x-ehos-contract-type" => "id",
                              "x-ehos-contract-refers-to" => "member",
                              "x-ehos-pseudonym" => "member", ...}
              }
            ]
          }
        ],
        "untyped_ids" => [
          %{"view" => "member_directory", "field" => "membership_id", "path" => [],
            "exit" => "pseudonym"}
        ],
        "unit_ids" => []
      }

  **Views.** The read models that the domain's contracts mark with `ei:`, by contract and
  read model. One without a mark is not in the document, its name included. `name` is its
  `table:`, which the export's query takes as `view`. A marked view is `exportable`, unless
  the compiler's check between modules refuses it, which a host can compile without. It
  then says `because`: `"no_table"`, with no `name`, or `"refused"`. It has no fields, no
  format, no title, no date and no medium. `title` and `date` name fields of a view read
  as documents: the one whose value is a document's title, and the one that says when what
  a document tells of happened. `medium` is `"transcript"` when its documents are what
  people said, written down (`ei: :transcript`), and `nil` when they are written texts.

  **Fields.** Only what leaves, in declaration order. `label` is the field's own, or
  without one the label of its value: the first in its chain of values that has one,
  through a list too, and `nil` when none has. `schema` is the field's JSON Schema
  as EHOS takes it, in the keywords its reader accepts: a leaf that carries
  `x-ehos-pseudonym` leaves as a pseudonym in that domain, which is an application's
  subject, `ehos.person` for an EHOS person's `sub`, or `untyped:id` for an identifier
  nobody typed, one domain for the whole application; a leaf without one leaves as it is. A
  leaf of free text carries `x-ehos-contract-text: true`, and no other leaf does: a name in
  it leaves as it is, so the review marks it. `exit` is `"pseudonym"` when a leaf of the
  field carries `x-ehos-pseudonym`, `"plain"` otherwise. A leaf that counts
  something says what in `x-ehos-contract-unit`, the `unit:` of its value, as `cents`; the
  value itself is sent as the read model holds it. `personal_allowed`
  says a personal field leaves because the field says so (`ei: :allowed` or
  `ei: :ehos_person`).

  **Format.** A hash of what a row of the view is: its fields' names, types, referents,
  pseudonym domains, enum members, units, nullability and whether each is personal, its
  key and its document form, title and date. A
  label does not move it, nor does the medium, nor `x-ehos-contract-text`: a row has the
  same bytes either way. Each page the export serves carries it, and a cursor of another
  format is refused, so EHOS compares the two and never computes it.

  **For the review.** `untyped_ids` lists every identifier with no referent in an
  exportable view, and how it leaves; `unit_ids` every identifier of a unit, which leaves
  as it is.

  Every object's keys are sorted when encoded (`encode/2`), so two documents compare with
  `diff`. Its JSON Schema is `schema_path/0`.
  """

  alias EhosContract.{Digest, JsonSchema, Model}
  alias EhosContract.EiExport.Fields

  @version "ehos.ei_export/v1"

  @doc "The format this module writes, `\"ehos.ei_export/v1\"`."
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  The document of `domain`, a module or a model, over `contracts`, modules or models:
  those of the domain are read, any other is left out.

  Raises `ArgumentError` when a read model leaves, as `leaves?/1` says, and a label or a
  context's name holds a control or an invisible character, which EHOS refuses in a document it
  shows in a review. A document where no read model leaves is not checked: EHOS gets no such
  document.
  """
  @spec build(module() | map(), [module() | map()]) :: map()
  def build(domain, contracts) do
    domain = Model.fetch(domain)

    models =
      contracts
      |> Enum.map(&Model.fetch/1)
      |> Enum.filter(&(&1.domain == domain.module))
      |> Enum.uniq_by(& &1.module)

    views = Fields.views(domain, models)
    exportable = Enum.filter(views, & &1.exportable)

    document = %{
      "schema" => @version,
      "application" => Atom.to_string(domain.name),
      "entities" => domain.entities |> Enum.sort_by(& &1.name) |> Enum.map(&entity/1),
      "views" => Enum.map(views, &view/1),
      "untyped_ids" => Enum.flat_map(exportable, & &1.untyped_ids) |> Enum.map(&listed/1),
      "unit_ids" => Enum.flat_map(exportable, & &1.unit_ids) |> Enum.map(&listed/1)
    }

    if leaves?(document), do: visible!(document)
    document
  end

  # The format of `view`, as the resolver gives it: what a page of its rows carries, and
  # what a cursor is bound to. `nil` for a view that does not leave. The medium is not in it:
  # it changes no row, so a change of it alone starts no new read. Called by the export's
  # door.
  @doc false
  @spec format(Fields.view()) :: String.t() | nil
  def format(%{exportable: false}), do: nil

  def format(view) do
    Digest.document_hash(%{
      "document" => view.document,
      "title" => name(view.title),
      "date" => name(view.date),
      "key" => Enum.map(view.key, &Atom.to_string/1),
      "fields" => for(field <- view.fields, field.tree != nil, do: canonical(field))
    })
  end

  @doc """
  The document as JSON, every object's keys sorted, so the same declarations give the
  same bytes. `pretty: true` indents it.
  """
  @spec encode(map(), keyword()) :: String.t()
  def encode(document, opts \\ []),
    do: document |> ordered() |> Jason.encode!(pretty: Keyword.get(opts, :pretty, false))

  @doc """
  Whether EHOS's reader may read at least one read model of `document`, an export document
  as `build/2` gives it. A bundle carries the document only then. An application that marks
  no read model has no views, so nothing of it leaves.

      Document.leaves?(%{"views" => [%{"name" => "member_directory", "exportable" => true}]})
      #=> true

      Document.leaves?(%{"views" => []})
      #=> false
  """
  @spec leaves?(map()) :: boolean()
  def leaves?(document), do: Enum.any?(document["views"], & &1["exportable"])

  # What a document lets out, in one sentence, for the tasks that write it: this package's
  # `ehos_contract.ei_export` and `ehos_contract.bundle` of `ehos_contract_auth`.
  @doc false
  @spec summary(map()) :: String.t()
  def summary(%{"views" => []}),
    do: "the contracts mark no read model with ei:, so nothing leaves for EHOS's reader"

  def summary(%{"views" => views}) do
    open = Enum.count(views, & &1["exportable"])

    "EHOS's reader may read #{open} of the #{length(views)} read models that the contracts " <>
      "mark with ei:"
  end

  @doc "Where the JSON Schema of an `ehos.ei_export/v1` document is: in the package's `priv/schema`."
  @spec schema_path() :: Path.t()
  def schema_path, do: Application.app_dir(:ehos_contract, "priv/schema/ei_export.v1.json")

  defp entity(entity) do
    subject = Map.get(entity, :subject)

    %{
      "name" => Atom.to_string(entity.name),
      "label" => entity.label,
      "person" => subject != nil,
      "subject" => name(subject)
    }
  end

  defp view(view) do
    exported = if view.exportable, do: Enum.filter(view.fields, &(&1.tree != nil)), else: []

    %{
      "name" => view.name,
      "contract" => view.contract,
      "read_model" => Atom.to_string(view.read_model),
      "label" => view.label,
      "context" => Atom.to_string(view.context),
      "exportable" => view.exportable,
      "because" => name(view.because),
      "document" => view.document,
      "title" => name(view.title),
      "date" => name(view.date),
      "medium" => name(view.medium),
      "key" => Enum.map(view.key, &Atom.to_string/1),
      "format" => format(view),
      "fields" => Enum.map(exported, &field/1)
    }
  end

  defp field(field) do
    pseudonym? =
      Enum.any?(Fields.leaves(field.tree), fn {_path, leaf} -> leaf.pseudonym != nil end)

    %{
      "name" => Atom.to_string(field.name),
      "label" => field.shown,
      "exit" => if(pseudonym?, do: "pseudonym", else: "plain"),
      "personal_allowed" => field.personal,
      "schema" => JsonSchema.exported(field)
    }
  end

  defp listed(entry) do
    entry
    |> Map.new(fn
      {:path, path} -> {"path", Enum.map(path, &Atom.to_string/1)}
      {key, value} -> {Atom.to_string(key), name(value)}
    end)
  end

  # What a row of the field is, without a word a person reads: a label moves no format.
  defp canonical(field) do
    %{
      "name" => Atom.to_string(field.name),
      "nullable" => field.optional or field.personal,
      "personal" => field.personal,
      "tree" => shape(field.tree)
    }
  end

  defp shape(%{kind: :leaf} = leaf) do
    %{
      "type" => type(leaf.type),
      "values" => Enum.map(leaf.values, &Atom.to_string/1),
      "unit" => name(leaf.unit),
      "refers_to" => name(leaf.refers_to),
      "pseudonym" => leaf.pseudonym
    }
  end

  defp shape(%{kind: :list, items: items}), do: %{"list" => shape(items)}

  defp shape(%{kind: :composite} = composite) do
    %{
      "value" => Atom.to_string(composite.value),
      "members" =>
        for member <- composite.members do
          %{
            "name" => Atom.to_string(member.name),
            "nullable" => member.optional,
            "tree" => shape(member.tree)
          }
        end
    }
  end

  defp type({:enum, members}),
    do: %{
      "enum" =>
        Enum.map(members, fn
          {name, _label} -> name
          name -> name
        end)
        |> Enum.map(&Atom.to_string/1)
    }

  defp type(type), do: Atom.to_string(type)

  defp name(nil), do: nil
  defp name(atom) when is_atom(atom), do: Atom.to_string(atom)
  defp name(other), do: other

  # Words EHOS shows in a review: no control character, and none that hides itself.
  @invisible ~r/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/u

  defp visible!(document) do
    words =
      for(e <- document["entities"], do: {"entity #{e["name"]}", e["label"]}) ++
        Enum.flat_map(document["views"], fn v ->
          [{"view #{v["read_model"]} of #{v["contract"]}", v["label"]}, {"context", v["context"]}] ++
            for f <- v["fields"] do
              {"field #{f["name"]} of #{v["read_model"]} (its own label, or its value's)",
               f["label"]}
            end
        end)

    bad = for {where, word} <- words, is_binary(word), Regex.match?(@invisible, word), do: where

    if bad != [] do
      raise ArgumentError,
            "a label EHOS shows holds a control or an invisible character: " <>
              Enum.join(Enum.uniq(bad), ", ")
    end
  end

  defp ordered(map) when is_map(map) do
    map
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {key, value} -> {key, ordered(value)} end)
    |> Jason.OrderedObject.new()
  end

  defp ordered(list) when is_list(list), do: Enum.map(list, &ordered/1)
  defp ordered(other), do: other
end
