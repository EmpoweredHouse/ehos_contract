defmodule EhosContract.EiExport.Fields do
  # What of a read model leaves for EHOS's reader, decided in one place (#808). For each
  # read model that a domain's contracts mark: whether it leaves, and for each of its row
  # fields the tree of what leaves, members pruned, each leaf with its referent and the
  # pseudonym EHOS gives it. The refusal of free text (P8), the document
  # `ehos.ei_export/v1` with its JSON Schemas, and the export's door read this, never the
  # declarations. It is pure: a model in, data out.
  #
  # A read model leaves when its contract marks it, `ei: :rows`, `:document` or
  # `:transcript`, and it has a `table:`. Without a mark nothing of it leaves, and the
  # export does not name it: no one has decided that it may leave.
  #
  # What of a field leaves, rule by rule, the first that applies deciding:
  #
  # 1. the field is `ei: :blocked`: nothing;
  # 2. a value declared `ei: :blocked`, at any depth, through the aliases: nothing of the
  #    field or the member that holds it;
  # 3. a member of a value that is `personal:`: nothing of the member, and nothing lifts
  #    it, since it is someone's data the field's marks do not see;
  # 4. the field is `ei: :allowed`: it leaves as it is, personal or not, and an id with no
  #    referent leaves plain; the field is `ei: :ehos_person`: every leaf leaves as a
  #    pseudonym of an EHOS person, personal or not. Neither lifts 1-3;
  # 5. the field is `personal:`: nothing;
  # 6. otherwise the field leaves, its tree pruned by 2 and 3. A value whose members are
  #    all pruned is absent, and so is a field or a member of it.
  #
  # A leaf's referent is the first `refers_to` met from its field down: the field's own,
  # then each value's along the alias chain, into a list's items too; a member starts
  # again from its own. A leaf leaves as a pseudonym, in the first of these that applies:
  #
  # - of `ehos.person`, under a field marked `ei: :ehos_person`;
  # - of the subject its field or member identifies (`subject:`);
  # - of the subject its referent's entity identifies (an entity's `subject:`);
  # - not at all, when its referent is a unit of the domain's contracts: listed in
  #   `unit_ids` for the review;
  # - of `untyped:id`, when it is an id with none of these, so that nobody's id leaves in
  #   clear because nobody typed it; plain under `ei: :allowed`. Either way listed in
  #   `untyped_ids`. One domain for the application, so that equal ids in two views have
  #   equal pseudonyms and the views join: equal values of two untyped ids link, even
  #   where one of them holds a person's id nobody typed.
  #
  # Anything else leaves plain.
  @moduledoc false

  alias EhosContract.DslRules

  @marks [:rows, :document, :transcript]
  @built_in EhosContract.Domain.Rules.built_in_types()
  @person "ehos.person"
  @untyped "untyped:id"

  @typedoc "A node of what a field sends: a leaf, a list of one, or a value of members."
  @type tree :: leaf() | %{kind: :list, items: tree()} | composite()

  @type leaf :: %{
          kind: :leaf,
          type: atom() | {:enum, list()},
          values: [atom()],
          unit: atom() | nil,
          refers_to: atom() | nil,
          subject: atom() | nil,
          code: boolean(),
          pseudonym: String.t() | nil,
          listed: :untyped | :unit | nil
        }

  @type composite :: %{kind: :composite, value: atom(), members: [member()]}

  @type member :: %{
          name: atom(),
          label: String.t() | nil,
          optional: boolean(),
          tree: tree()
        }

  @typedoc """
  A row field. `label` is the one its contract gives it, which a page of documents shows
  and P9 asks for; `shown` is what the export document shows: that one, or without it the
  label of its value.
  """
  @type field :: %{
          name: atom(),
          label: String.t() | nil,
          shown: String.t() | nil,
          optional: boolean(),
          personal: boolean(),
          subject: atom() | nil,
          mark: :blocked | :allowed | :ehos_person | nil,
          tree: tree() | nil,
          because: :blocked | :personal | :absent | nil
        }

  @type view :: %{
          contract: String.t(),
          module: module(),
          context: atom(),
          read_model: atom(),
          label: String.t(),
          name: String.t() | nil,
          delivery: atom(),
          exportable: boolean(),
          because: :unmarked | :no_table | :refused | nil,
          document: boolean(),
          title: atom() | nil,
          date: atom() | nil,
          medium: :transcript | nil,
          key: [atom()],
          fields: [field()],
          untyped_ids: [map()],
          unit_ids: [map()]
        }

  @type scope :: %{values: map(), entities: map(), units: MapSet.t(atom())}

  @doc "The pseudonym domain of an EHOS person's `sub`, which EHOS hashes alike everywhere."
  @spec person() :: String.t()
  def person, do: @person

  @doc """
  What a domain's contracts name, as the resolver reads it: its values and entities by
  name, and the units of every contract of the domain, which a reference may name.
  """
  @spec scope(map(), [map()]) :: scope()
  def scope(domain, contracts) do
    %{
      values: Map.new(domain.values, &{&1.name, &1}),
      entities: Map.new(domain.entities, &{&1.name, &1}),
      units: MapSet.new(for c <- contracts, u <- c.units, do: u.name)
    }
  end

  @doc """
  Whether the contract marks `read_model` for EHOS's reader: `ei: :rows`, `:document` or
  `:transcript`. Any other value is none, so a model that says what this release does not
  know keeps the read model in the application.
  """
  @spec marked?(map()) :: boolean()
  def marked?(read_model), do: Map.get(read_model, :ei) in @marks

  @doc """
  The read models that `contracts`, a domain's, mark for EHOS's reader, by contract and
  read model, each as it is served (`served/1`). One without a mark is not among them.
  """
  @spec views(map(), [map()]) :: [view()]
  def views(domain, contracts) do
    scope = scope(domain, contracts)

    for contract <- Enum.sort_by(contracts, & &1.id),
        read_model <- Enum.sort_by(contract.read_models, & &1.name),
        marked?(read_model),
        do: served(view(contract, read_model, scope), contracts)
  end

  @doc """
  A view as EHOS's reader is served it. The compiler refuses, between modules, a field
  of a view that leaves when it holds free text nobody decided on, when it is a key field
  that does not leave, when it is `ei: :ehos_person` and holds what is not an id or a
  string, when it counts in a unit that is not a snake_case name, or when it has a
  `subject:` its members do not take (`problems/2`); a title that is not one plain value of
  no one's personal data (`title_problem/1`); a date that is not one plain date
  (`date_problem/1`); and either on a view that is not a document. A host may compile
  without that check, so what it would refuse does not leave here either: such a view is
  not exportable, `because: :refused`, such a title is not shown, and such a date is not
  used. A view that does not leave names neither, nor a medium. The compiler's other
  checks of a document, a label on each field and one document view for each referent,
  are not held here.
  """
  @spec served(view()) :: view()
  def served(%{exportable: true} = view) do
    if Enum.any?(view.fields, &(problems(view, &1) != [])) do
      refused(view)
    else
      title = if view.document and title_problem(view) == nil, do: view.title
      date = if view.document and date_problem(view) == nil, do: view.date
      %{view | title: title, date: date}
    end
  end

  def served(view), do: undescribed(view)

  defp refused(view), do: undescribed(%{view | exportable: false, because: :refused})

  # Without what only a view that leaves says of its documents.
  defp undescribed(view), do: %{view | title: nil, date: nil, medium: nil}

  @doc """
  `view` as `served/1` gives it, and not exportable either when another read model of
  `contracts`, the application's, keeps its rows in the same table, compared without
  case, which the compiler also refuses: the table would not say whose rows it holds.
  """
  @spec served(view(), [map()]) :: view()
  def served(view, contracts) do
    served = served(view)

    if served.exportable and shared?(view.name, contracts), do: refused(served), else: served
  end

  defp shared?(table, contracts) do
    owners =
      for c <- contracts,
          r <- c.read_models,
          is_binary(Map.get(r, :table)),
          String.downcase(r.table) == String.downcase(table),
          do: r

    length(owners) > 1
  end

  @doc """
  What the compiler refuses in `field` of `view`, a view that leaves: `{:free_text,
  paths}`, the paths of text nobody decided on; `:unkeyed`, a key field that does not
  leave; `{:ehos_person, types}`, the types other than `:id` and `:string` a field marked
  `ei: :ehos_person` holds; `{:unit, units}`, the units it counts in whose names are not
  snake_case, which the export document could not say; `:subject`, a `subject:` on a value
  made of fields, or on a list of them, which each leave by their own marks (`X3`).
  """
  @spec problems(view(), field()) :: [
          {:free_text, [[atom()]]}
          | :unkeyed
          | {:ehos_person, [term()]}
          | {:unit, [atom()]}
          | :subject
        ]
  def problems(view, field) do
    leaves = if field.tree == nil, do: [], else: leaves(field.tree)
    text = for {path, leaf} <- leaves, field.mark != :allowed, text?(leaf), do: path

    others =
      for {_path, leaf} <- leaves,
          field.mark == :ehos_person,
          leaf.type not in [:id, :string],
          uniq: true,
          do: leaf.type

    units =
      for {_path, leaf} <- leaves,
          leaf.unit != nil and not DslRules.name?(leaf.unit),
          uniq: true,
          do: leaf.unit

    Enum.concat([
      if(text == [], do: [], else: [{:free_text, text}]),
      if(field.name in view.key and field.tree == nil, do: [:unkeyed], else: []),
      if(others == [], do: [], else: [{:ehos_person, others}]),
      if(units == [], do: [], else: [{:unit, units}]),
      if(field.subject != nil and composite?(field.tree), do: [:subject], else: [])
    ])
  end

  defp composite?(%{kind: :composite}), do: true
  defp composite?(%{kind: :list, items: items}), do: composite?(items)
  defp composite?(_leaf_or_nothing), do: false

  @doc """
  Why a view's `title:` cannot be shown, or `nil` when it can or there is none: it names
  no field (`:missing`), a field that does not leave (`:withheld`), one that is not one
  value (`:not_one_value`), one of someone's personal data (`:personal`), or one that
  leaves as a pseudonym (`:pseudonym`).
  """
  @spec title_problem(view()) ::
          :missing | :withheld | :not_one_value | :personal | :pseudonym | nil
  def title_problem(%{title: nil}), do: nil

  def title_problem(view) do
    case one_value(view, view.title) do
      problem when is_atom(problem) -> problem
      %{personal: true} -> :personal
      %{tree: %{pseudonym: pseudonym}} when pseudonym != nil -> :pseudonym
      _field -> nil
    end
  end

  @doc """
  Why a view's `date:` cannot be used, or `nil` when it can or there is none: it names no
  field (`:missing`), a field that does not leave (`:withheld`), one that is not one value
  (`:not_one_value`), one whose value is not a `:date` or a `:timestamp` (`:not_a_date`),
  or one that leaves as a pseudonym (`:pseudonym`). It may be of someone's personal data,
  when it leaves with `ei: :allowed`: unlike a title, it is shown only in its own document.
  """
  @spec date_problem(view()) ::
          :missing | :withheld | :not_one_value | :not_a_date | :pseudonym | nil
  def date_problem(%{date: nil}), do: nil

  def date_problem(view) do
    case one_value(view, view.date) do
      problem when is_atom(problem) -> problem
      %{tree: %{type: type}} when type not in [:date, :timestamp] -> :not_a_date
      %{tree: %{pseudonym: pseudonym}} when pseudonym != nil -> :pseudonym
      _field -> nil
    end
  end

  # The field `name` of the view, when it leaves as one value; otherwise why not.
  defp one_value(view, name) do
    case Enum.find(view.fields, &(&1.name == name)) do
      nil -> :missing
      %{tree: nil} -> :withheld
      %{tree: %{kind: :leaf}} = field -> field
      _list_or_composite -> :not_one_value
    end
  end

  @doc "What of `read_model`, of `contract`, leaves (see the moduledoc)."
  @spec view(map(), map(), scope()) :: view()
  def view(contract, read_model, scope) do
    name = Map.get(read_model, :table)
    mark = Map.get(read_model, :ei)

    because =
      cond do
        not marked?(read_model) -> :unmarked
        name == nil -> :no_table
        true -> nil
      end

    called = name || Atom.to_string(read_model.name)
    fields = Enum.map(read_model.fields, &field(&1, scope))

    %{
      contract: contract.id,
      module: contract.module,
      context: contract.context,
      read_model: read_model.name,
      label: read_model.label,
      name: name,
      delivery: read_model.delivery,
      exportable: because == nil,
      because: because,
      document: mark in [:document, :transcript],
      title: Map.get(read_model, :title),
      date: Map.get(read_model, :date),
      medium: if(mark == :transcript, do: :transcript),
      key: Map.get(read_model, :key, []),
      fields: fields,
      untyped_ids: listed(fields, called, :untyped),
      unit_ids: listed(fields, called, :unit)
    }
  end

  @doc """
  The referent a view's rows are keyed by: that of its one key field, when the field
  leaves as one value that refers to something; otherwise `nil`. A reference to it in a
  document is the title of this view's document, when this view is one.
  """
  @spec keyed_by(view()) :: atom() | nil
  def keyed_by(%{key: [name]} = view) do
    case Enum.find(view.fields, &(&1.name == name)) do
      %{tree: %{kind: :leaf, refers_to: referent}} -> referent
      _other -> nil
    end
  end

  def keyed_by(_view), do: nil

  @doc "Each leaf of `tree`, with the names of the members on the way to it."
  @spec leaves(tree(), [atom()]) :: [{[atom()], leaf()}]
  def leaves(tree, path \\ [])
  def leaves(%{kind: :leaf} = leaf, path), do: [{path, leaf}]
  def leaves(%{kind: :list, items: items}, path), do: leaves(items, path)

  def leaves(%{kind: :composite, members: members}, path),
    do: Enum.flat_map(members, &leaves(&1.tree, path ++ [&1.name]))

  @doc """
  Whether a leaf is text a person may have typed: a `:string`, not of a value declared a
  code, and not sent as a pseudonym.
  """
  @spec text?(leaf()) :: boolean()
  def text?(leaf), do: leaf.type == :string and not leaf.code and leaf.pseudonym == nil

  @doc """
  The paths under a field of `type` that hold text, through `values`, a domain's values
  by name, for a reader of the log rather than of the export: personal members are
  someone's data, and a code is not text a person typed. `ei:` decides nothing here.
  """
  @spec text_paths(term(), map(), [atom()]) :: [[atom()]]
  def text_paths(type, values, path), do: text_paths(type, values, path, MapSet.new())

  # `seen` stops a value that names itself, which D3 refuses, from looping here if it ever
  # compiled.
  defp text_paths(:string, _values, path, _seen), do: [path]
  defp text_paths({:list, type}, values, path, seen), do: text_paths(type, values, path, seen)

  defp text_paths(name, values, path, seen) when is_atom(name) do
    case Map.get(values, name) do
      %{code: true} ->
        []

      %{fields: [_ | _] = fields} ->
        if MapSet.member?(seen, name),
          do: [],
          else:
            for(
              f <- fields,
              f.personal == nil,
              p <- text_paths(f.type, values, path ++ [f.name], MapSet.put(seen, name)),
              do: p
            )

      %{type: type} when type != nil ->
        if MapSet.member?(seen, name),
          do: [],
          else: text_paths(type, values, path, MapSet.put(seen, name))

      _built_in_or_unknown ->
        []
    end
  end

  defp text_paths(_type, _values, _path, _seen), do: []

  # --- a field ----------------------------------------------------------------------

  defp field(field, scope) do
    mark = Map.get(field, :ei)
    personal? = Map.get(field, :personal) != nil

    resolved = %{
      name: field.name,
      label: Map.get(field, :label),
      shown: Map.get(field, :label) || value_label(field.type, scope.values),
      optional: Map.get(field, :optional, false),
      personal: personal?,
      subject: Map.get(field, :subject),
      mark: mark
    }

    walked =
      if mark == :blocked,
        do: :blocked,
        else: walk(field.type, start(field), scope, MapSet.new())

    {tree, because} =
      cond do
        walked == :blocked -> {nil, :blocked}
        personal? and mark not in [:allowed, :ehos_person] -> {nil, :personal}
        walked == :absent -> {nil, :absent}
        true -> {exits(walked, mark, scope), nil}
      end

    Map.merge(resolved, %{tree: tree, because: because})
  end

  # The label of the first value in a type's chain that has one, through lists; of a value
  # made of fields its own, never a member's. A value already followed is not followed
  # again, since a cycle is D3's.
  defp value_label({:list, items}, values), do: value_label(items, values)

  defp value_label(name, values) do
    case values do
      %{^name => %{label: label}} when label != nil -> label
      %{^name => %{type: type}} -> value_label(type, Map.delete(values, name))
      _built_in_or_undeclared -> nil
    end
  end

  defp start(declared),
    do: %{
      refers_to: Map.get(declared, :refers_to),
      subject: Map.get(declared, :subject),
      values: [],
      unit: nil,
      code: false
    }

  # --- the walk down a type ---------------------------------------------------------

  defp walk({:list, items}, ctx, scope, seen) do
    case walk(items, ctx, scope, seen) do
      pruned when pruned in [:blocked, :absent] -> pruned
      tree -> %{kind: :list, items: tree}
    end
  end

  defp walk({:id, entity}, ctx, _scope, _seen) when is_atom(entity),
    do: leaf(:id, %{ctx | refers_to: ctx.refers_to || entity})

  defp walk({:enum, _members} = enum, ctx, _scope, _seen), do: leaf(enum, ctx)
  defp walk(type, ctx, _scope, _seen) when type in @built_in, do: leaf(type, ctx)

  defp walk(name, ctx, scope, seen) when is_atom(name) do
    value = Map.get(scope.values, name)

    cond do
      # Not a value of the domain: X3 refuses it between modules.
      value == nil -> leaf(name, ctx)
      Map.get(value, :ei) == :blocked -> :blocked
      # A value that names itself: D3 refuses it.
      MapSet.member?(seen, name) -> :absent
      value.fields != [] -> composite(value, value.fields, scope, MapSet.put(seen, name))
      true -> walk(value.type, chained(ctx, value), scope, MapSet.put(seen, name))
    end
  end

  # A malformed type: F2 refuses it.
  defp walk(_type, _ctx, _scope, _seen), do: :absent

  defp chained(ctx, value) do
    %{
      ctx
      | refers_to: ctx.refers_to || Map.get(value, :refers_to),
        values: ctx.values ++ [value.name],
        unit: ctx.unit || Map.get(value, :unit),
        code: ctx.code or Map.get(value, :code, false)
    }
  end

  defp composite(value, fields, scope, seen) do
    members =
      for member <- fields,
          Map.get(member, :personal) == nil,
          tree = walk(member.type, start(member), scope, seen),
          is_map(tree) do
        %{
          name: member.name,
          label: Map.get(member, :label),
          optional: Map.get(member, :optional, false),
          tree: tree
        }
      end

    if members == [], do: :absent, else: %{kind: :composite, value: value.name, members: members}
  end

  defp leaf(type, ctx) do
    Map.merge(
      %{kind: :leaf, type: type},
      Map.take(ctx, [:values, :unit, :refers_to, :subject, :code])
    )
  end

  # --- how each leaf leaves ---------------------------------------------------------

  defp exits(%{kind: :leaf} = leaf, mark, scope) do
    entity_subject =
      with name when name != nil <- leaf.refers_to,
           %{} = entity <- Map.get(scope.entities, name),
           do: Map.get(entity, :subject)

    {pseudonym, listed} =
      cond do
        mark == :ehos_person -> {@person, nil}
        leaf.subject != nil -> {Atom.to_string(leaf.subject), nil}
        entity_subject != nil -> {Atom.to_string(entity_subject), nil}
        leaf.refers_to != nil and MapSet.member?(scope.units, leaf.refers_to) -> {nil, :unit}
        leaf.type == :id and leaf.refers_to == nil and mark == :allowed -> {nil, :untyped}
        leaf.type == :id and leaf.refers_to == nil -> {@untyped, :untyped}
        true -> {nil, nil}
      end

    Map.merge(leaf, %{pseudonym: pseudonym, listed: listed})
  end

  defp exits(%{kind: :list, items: items} = list, mark, scope),
    do: %{list | items: exits(items, mark, scope)}

  defp exits(%{kind: :composite, members: members} = composite, mark, scope) do
    members = Enum.map(members, &%{&1 | tree: exits(&1.tree, mark, scope)})
    %{composite | members: members}
  end

  defp listed(fields, view, kind) do
    for field <- fields,
        field.tree != nil,
        {path, leaf} <- leaves(field.tree),
        leaf.listed == kind do
      case kind do
        :untyped ->
          exit = if leaf.pseudonym == nil, do: "plain", else: "pseudonym"
          %{view: view, field: field.name, path: path, exit: exit}

        :unit ->
          %{view: view, field: field.name, path: path, refers_to: leaf.refers_to}
      end
    end
  end
end
