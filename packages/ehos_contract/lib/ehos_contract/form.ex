defmodule EhosContract.Form do
  # #474: a form checks what a person typed with the rules dispatch applies, read
  # from the command's declaration, never a second copy of them in the application.
  @moduledoc """
  An `Ecto.Changeset` for a form that issues a command, built from the command's
  declaration: which fields it has, their types, and the invariants of the domain values
  they hold. The form is checked while the person types, with the same rules dispatch
  applies, and the application writes none of them a second time.

  A form that records an event (one an actor records, `recorded_by:`) or asks a query
  (a search or a filter over a read model) is built the same way, from the event's fields
  or the query's params. And
  "a form" is any input that arrives as text, a CSV import or a console among them, not
  only an HTML page.

      data = %{invoice_id: socket.assigns.invoice_id}

      # mount, and phx-change="validate"
      changeset = EhosContract.Form.changeset({:command, "billing.issue_invoice"}, params, data: data)
      assign(socket, :form, to_form(changeset, action: :validate))

      # phx-submit="save": the person's credential sends the params, as /api does
      case EhosContract.call({:command, "billing.issue_invoice"}, params,
             actor: actor, form: true, data: data
           ) do
        {:ok, _receipt} ->
          ...

        {:error, reason} ->
          changeset = EhosContract.Form.refused(changeset, reason, at: [issued_once: :period])
          assign(socket, :form, to_form(changeset))
      end

  `EhosContract.call/3` with `form: true` reads the params as this module does, and asks
  the `EhosContract.Authorizer` before it reads them, as for every caller with a
  credential. The changeset is the person's feedback: its errors while they type, and
  what `call/3` refused.

  **What it reads** is what a form sends: every value as text, a field left blank
  (`""`, or only spaces) as absent, a list as `inputs_for` sends its rows. A select's
  text is found among an enum's members without creating an atom.

  **What it checks** is the shape of the input, and nothing else: that a required field
  is there, that each value is of its declared type, and that a domain value keeps its
  own invariants, a billing period written `YYYY-MM` or an amount that is not negative,
  asked of the domain as dispatch asks them. The invariants of the unit the command
  addresses, and the command's constraints, are not asked here: they need the unit's
  history, and come back as dispatch's refusal.

  **Each problem is an error at its field**, with the engine's reason in its keyword
  list, so the application writes its own words for it (with `Ecto.Changeset.traverse_errors/2`
  or its error helper), in its client's language. The engine writes no words of its own
  beyond Ecto's stock messages:

    * a field that is missing: `{"can't be blank", validation: :required}`;
    * a value not of its type: `{"is invalid", validation: :type}`;
    * a domain value that breaks one of its invariants:
      `{"is invalid", validation: :invariant, invariant: :positive}`.

  **A domain value with fields, or a list of them, is a row each**, which
  `Phoenix.Component.inputs_for/1` renders: each row is a changeset of its own, its
  problems at its fields, and an invariant of the value as a whole, which no single field
  holds, on the row's `:base`. The form is invalid while any row is; the field that holds
  the rows carries no error of theirs. A list that is not rows, or a required value left
  out, is an error at that field.

      <.inputs_for :let={line} field={@form[:items]}>
        <.input field={line[:title]} label="Line" />
        <.input field={line[:quantity]} type="number" label="Quantity" />
      </.inputs_for>

  **What it does not take from the params:**

    * a field the host supplies (`supplied_by: :host`): `EhosContract.call/3` asks the
      `EhosContract.Supplier` for it, and refuses it in the params;
    * the identity of a unit the command creates, when the unit's identity is
      `generated: :uuid`, which dispatch gives;
    * the identity of the unit the form edits: the page puts it in `data:`, and a value
      the params carry for it is ignored, so a person cannot point the form at another
      unit through the form. `EhosContract.call/3` holds the call so when the page gives it
      the same `data:`. Only the identity is held so: any other field `data:` gives is a
      value the params may change. Holding the form to its unit is not access: who
      may act on which unit is the `EhosContract.Authorizer`'s and the host's to say. When
      `data:` holds none, as on a form that creates a unit under an identity the person
      types, it is read from the params like any other field.

  What the form has that the command does not, a search box or a picker's query, stays
  the application's: put it in another changeset, or read it from the params yourself.

  **What `call/3` refuses comes back to the form** through `refused/3`: a field's problem
  at the field, and a rejection at the field the application names for its rule, or
  above the fields.

  The changeset's data is the command's struct (the event's, the query's), so `Phoenix.HTML.FormData` names the form
  after the command (`issue_invoice[...]`), unless `to_form/2` is given `as:`. An error
  that is the whole form's is at `:base`, which a command with a field named `base` shares.

  The rule behind it, from both sides, and a LiveView page that uses it:
  [Forms](forms.md) (`docs/forms.md` in the package).
  """

  alias EhosContract.{Codec, Dispatcher, EctoTypes, Model, Rejection, Supplier}

  # The key of an error that is the whole form's, not one field's.
  @form_error :base

  @typedoc "A changeset `changeset/4` built, over the struct of a command, a recorded event or a query."
  @type t :: Ecto.Changeset.t()

  @doc """
  The changeset of the capability EHOS grants by `capability`'s name, for a page that knows
  the name rather than the module, as `EhosContract.call/3` takes it: `{:command, name}`,
  `{:record, name}` or `{:query, name}`. `opts` are `changeset/4`'s, and `contracts:`, the
  contracts the name is looked up among, every registered one by default, as for `call/3`.

      EhosContract.Form.changeset({:command, "billing.issue_invoice"}, params, data: %{invoice_id: id})

  Like `changeset/4`, it checks the shape the contract declares, its fields, their types,
  an enum's members and the names of its values' invariants, and asks no
  `EhosContract.Authorizer`: whether the person may issue it is asked when it is sent, by
  `EhosContract.call/3`. Show the form only to whom the page means to.

  Raises `ArgumentError` when none of the contracts declares a capability of that kind and
  name.
  """
  @spec changeset({:command | :record | :query, String.t()}, map()) :: t()
  def changeset({_kind, _name} = capability, params), do: changeset(capability, params, [])

  @doc """
  `changeset/4` without options, or `changeset/2`'s capability with them: the first
  argument tells which.
  """
  @spec changeset(module(), module(), map()) :: t()
  @spec changeset({:command | :record | :query, String.t()}, map(), keyword()) :: t()
  def changeset(contract, command, params) when is_atom(contract),
    do: changeset(contract, command, params, [])

  def changeset({kind, name}, params, opts)
      when kind in [:command, :record, :query] and is_binary(name) and is_map(params) do
    {contracts, opts} = Keyword.pop_lazy(opts, :contracts, &EhosContract.Registry.contracts/0)

    case Dispatcher.route(contracts, kind, name) do
      {:ok, model, declaration} ->
        generated = if kind == :record, do: :event, else: kind
        module = Model.module_for(model, generated, declaration.name)
        changeset(model.module, module, params, opts)

      {:error, :not_found} ->
        raise ArgumentError, "no contract among those given declares #{kind} #{inspect(name)}"
    end
  end

  @doc """
  The changeset of `command` for the form's `params`: a command module of `contract`, or
  the module of an event it lets an actor record, or of one of its queries. An event's
  fields and a query's params are read and checked as a command's are; a query has no
  identity.

  `opts`:

    * `data:`, a map of the command's fields the form starts from, the identity of the
      unit an edit form changes among them. Its values are the command's as the engine
      holds them (an atom for an enum's member, a `Date`, a `Decimal`, a map for a domain
      value with fields), not as a form sends them. A field the params leave out keeps
      the value `data:` gives it, so an edit form need not render every field; one the
      params carry, even blank, is read from them. Leaving a field off the page does not
      protect it, since params that carry it set it: a value the page decides goes into
      the params before `EhosContract.call/3` (`Map.put/3`), or into the struct after
      `to_struct/1`.

  The changeset is valid when the params hold everything the command needs, in its
  types; it has no `action`, which `Phoenix.Component.to_form/2` is given.

      changeset =
        EhosContract.Form.changeset(Till, Till.Commands.PayIn, %{"amount" => "0"},
          data: %{till_id: "till-1"}
        )

      changeset.errors
      #=> [amount: {"is invalid", [validation: :invariant, invariant: :positive]}]

  Raises `ArgumentError` when `contract` is not a contract or `command` is none of its
  commands, recorded events or queries, and when `data:` names a field the command does not have, holds a value not of
  its field's type, holds an identity dispatch generates, or holds part of an identity of
  several fields: the page's mistakes, which dispatch would refuse at a field the person
  never sees.
  """
  @spec changeset(module(), module(), map(), keyword()) :: t()
  def changeset(contract, command, params, opts) when is_atom(contract) and is_map(params) do
    model = contract!(contract)
    declaration = declaration!(model, command)
    given = Keyword.get(opts, :data, %{})
    data = data!(command, given)
    values = Codec.values(model.domain)

    excluded = excluded(model, declaration)
    fixed = for field <- identity(model, declaration), Map.get(data, field) != nil, do: field
    data_fits!(model, declaration, given, values, excluded, fixed)
    cast = Enum.reject(declaration.fields, &(&1.name in excluded or &1.name in fixed))

    # What the form never reads is not kept either: `Phoenix.HTML.FormData` shows a field's
    # params when it has no change, so a tampered identity would be shown for the real one.
    sent = Map.drop(stringified(params), Enum.map(excluded ++ fixed, &to_string/1))

    build(declaration.fields, cast, sent, data, values, model.domain)
  end

  # A changeset over `data` for `fields`, reading those of `cast` from `params`: the form's
  # whole, or one row of a domain value with fields, which is built the same way.
  defp build(fields, cast, params, data, values, domain) do
    types = Map.new(fields, &{&1.name, field_type(&1, values)})

    {changes, rows, errors} =
      Enum.reduce(cast, {%{}, %{}, []}, &read_field(&1, params, data, values, domain, &2))

    changeset = Ecto.Changeset.change({data, types}, changes)

    changeset = %{
      changeset
      | changes: Map.merge(changeset.changes, rows),
        params: params,
        valid?: changeset.valid? and Enum.all?(rows, fn {_name, row} -> valid_rows?(row) end)
    }

    # `add_error/4` puts each in front, so the last field's goes in first.
    Enum.reduce(errors, changeset, fn {field, {message, keys}}, changeset ->
      Ecto.Changeset.add_error(changeset, field, message, keys)
    end)
  end

  # A field the params leave out keeps what `data:` gave it: an edit form need not render
  # every field. A domain value with fields becomes a changeset per row, which
  # `Phoenix.HTML.FormData`'s `inputs_for` shows with its own errors.
  defp read_field(field, params, data, values, domain, {changes, rows, errors}) do
    sent? = Map.has_key?(params, Atom.to_string(field.name))
    held = Map.get(data, field.name)

    case EctoTypes.shape(field.type, values) do
      :flat when not sent? and held != nil ->
        {changes, rows, errors}

      :flat ->
        case read(field, params, values, domain) do
          {:ok, value} -> {Map.put(changes, field.name, value), rows, errors}
          {:error, problem} -> {changes, rows, [{field.name, error(problem)} | errors]}
        end

      {cardinality, value} ->
        raw = if sent?, do: Map.get(params, Atom.to_string(field.name)), else: held
        # The rows of what `data:` holds. `inputs_for` builds rows from the data when a field
        # has no change, and cannot from a plain map, so a field always gets rows of its own.
        kept =
          cond do
            held == nil -> nil
            held == [] -> []
            true -> rows_of(cardinality, value, held, values, domain)
          end

        case {nested(cardinality, value, raw, sent?, values, domain), sent?} do
          {:absent, false} when held != nil ->
            {changes, Map.put(rows, field.name, kept), errors}

          # Cleared on purpose: the form sent it, blank.
          {:absent, true} when field.optional ->
            {changes, Map.put(rows, field.name, if(cardinality == :one, do: nil, else: [])),
             errors}

          {:absent, false} when field.optional ->
            {changes, rows, errors}

          {problem, _sent?} when problem in [:absent, :type] ->
            rows = if kept, do: Map.put(rows, field.name, kept), else: rows

            {changes, rows,
             [{field.name, error(if problem == :absent, do: :required, else: :type)} | errors]}

          {row_or_rows, _sent?} ->
            {changes, Map.put(rows, field.name, row_or_rows), errors}
        end
    end
  end

  defp rows_of(cardinality, value, held, values, domain) do
    case nested(cardinality, value, held, false, values, domain) do
      problem when problem in [:absent, :type] -> nil
      row_or_rows -> row_or_rows
    end
  end

  # A domain value with fields, one or a list, read from what the form sent or from `data:`.
  defp nested(_cardinality, _value, raw, _sent?, _values, _domain) when raw in [nil, ""],
    do: :absent

  # A list the form sent with no rows is an empty list, as dispatch takes one; a value with
  # no fields sent, or a list `data:` holds empty, is absent.
  defp nested(:many, _value, raw, true, _values, _domain) when raw == [] or raw == %{}, do: []

  defp nested(_cardinality, _value, raw, _sent?, _values, _domain) when raw == [] or raw == %{},
    do: :absent

  defp nested(:one, value, raw, sent?, values, domain) when is_map(raw),
    do: row(value, raw, sent?, values, domain)

  defp nested(:many, value, raw, sent?, values, domain) do
    case if(sent?, do: Codec.form_rows(raw), else: {:ok, raw}) do
      {:ok, items} when is_list(items) ->
        # The blank item a form sends so that a list with nothing chosen is sent at all.
        items = Enum.reject(items, &(is_binary(&1) and String.trim(&1) == ""))

        if Enum.all?(items, &is_map/1),
          do: Enum.map(items, &row(value, &1, sent?, values, domain)),
          else: :type

      _not_rows ->
        :type
    end
  end

  defp nested(_cardinality, _value, _raw, _sent?, _values, _domain), do: :type

  # One row: its fields read as the form's are, and, once they all fit, the value's own
  # invariants, which no single field holds, on the row's `:base`.
  #
  # A row's data is the value's struct (#486), so the command it is applied into holds
  # the struct dispatch asks of the field.
  defp row(value, raw, sent?, values, domain) do
    %{fields: fields} = declared = Map.fetch!(values, value)
    {params, data} = if sent?, do: {stringified(raw), %{}}, else: {%{}, plain(raw)}
    data = Codec.built(declared, Map.new(fields, &{&1.name, Map.get(data, &1.name)}))
    changeset = build(fields, fields, params, data, values, domain)

    whole = [%{name: :value, type: value}]

    with true <- changeset.valid?,
         [value: problem] <- Codec.problems(whole, %{value: applied(changeset)}, values, domain) do
      {message, keys} = error(problem)
      Ecto.Changeset.add_error(changeset, @form_error, message, keys)
    else
      _fits_or_already_refused -> changeset
    end
  end

  defp valid_rows?(nil), do: true
  defp valid_rows?(%Ecto.Changeset{valid?: valid?}), do: valid?
  defp valid_rows?(rows) when is_list(rows), do: Enum.all?(rows, &valid_rows?/1)

  # What a changeset holds, its rows applied into the structs a command's field carries.
  defp applied(%Ecto.Changeset{data: data, changes: changes}),
    do:
      Enum.reduce(changes, data, fn {name, value}, acc -> Map.put(acc, name, applied(value)) end)

  defp applied(rows) when is_list(rows), do: Enum.map(rows, &applied/1)
  defp applied(value), do: value

  # A row `data:` holds, as a map: an embedded schema's struct, from a read model, too.
  defp plain(%_{} = struct), do: Map.from_struct(struct)
  defp plain(map), do: map

  @doc """
  The struct a valid changeset holds, `{:ok, struct}`: the command for
  `EhosContract.dispatch/3`, the event for `EhosContract.record/3`, or the query for
  `EhosContract.query/3`. Or `{:error, changeset}` with the action `:insert`, so the form
  shows its errors.

  The fields the changeset does not take from the params are as `data:` gave them, or
  nil: dispatch with `supply: true` supplies the host's, and dispatch gives a generated
  identity.
  """
  @spec to_struct(t()) :: {:ok, struct()} | {:error, t()}
  def to_struct(%Ecto.Changeset{valid?: true} = changeset),
    do: {:ok, applied(changeset)}

  def to_struct(%Ecto.Changeset{} = changeset),
    do: {:error, %{changeset | action: :insert}}

  @doc """
  The changeset with what `EhosContract.call/3` refused put back on it, for the form to
  show, with the action `:insert`. It takes every reason `call/3` answers, and what
  `dispatch/3`, `record/3` and `query/3` answer. An error the changeset already holds at
  the same field is not put again.

    * `{:invalid, problems}`: each problem at its field, as `changeset/4` puts its own,
      and an entity the host does not have (`:unknown`, a company id that names no
      company) as `{"does not exist", validation: :unknown}`. A problem at a field the
      form never sent, the identity in `data:` or a field the host supplies, or at a
      field of rows, which `inputs_for` shows nothing at, goes on `:base` with `field:`
      naming it, so it is never shown at an input that is not there;
    * an `EhosContract.Rejection`, a rule of the unit or a constraint of the command that
      refused it: `{"was refused", validation: :rejected, invariant: name, label: label}`,
      at the field `at:` names for the rule, or at `:base`, the whole form's, when it names
      none. `label` is the rule as the contract states it, `label/3`'s answer: the page may
      show it where it writes no message of its own. A rule names no field, and the
      rejection carries none of the values, so which field it is about is the
      application's to say;
    * anything else, a capability the person lacks, an idempotency key, the host failing
      to supply a field, a unit not created yet (`:not_created`), a credential missing
      (`:no_actor`), a capability no contract declares (`:not_found`): the changeset
      unchanged but for its action. None of those is a field's, and the page says it in
      its own words, from the reason it holds.

  `opts`:

    * `at:`, a keyword list from a rule's name to the field a rejection on it is shown
      at: `at: [issued_once: :period]`.

  ```elixir
  {:error, %EhosContract.Rejection{invariant: :issued_once}} = EhosContract.call(...)
  changeset = EhosContract.Form.refused(changeset, reason, at: [issued_once: :period])
  changeset.errors
  #=> [period: {"was refused",
  #=>   [validation: :rejected, invariant: :issued_once, label: "An invoice is issued once"]}]
  ```

  Raises `ArgumentError` when `at:` names a field the command does not have.
  """
  @spec refused(t(), term(), keyword()) :: t()
  def refused(%Ecto.Changeset{data: %command{}} = changeset, reason, opts \\ []) do
    at = at!(command, Keyword.get(opts, :at, []))

    # An error the changeset already holds is not put twice: `call/3` reads the params as the
    # changeset does, so a field's problem comes back from it as the changeset found it.
    reason
    |> refusal_errors(at, shown(changeset), command)
    |> Enum.reject(&(&1 in changeset.errors))
    |> Enum.reduce(%{changeset | action: :insert}, fn {field, {message, keys}}, changeset ->
      Ecto.Changeset.add_error(changeset, field, message, keys)
    end)
  end

  # The fields a problem can be shown at: those the form sent that are not rows, whose field
  # `inputs_for` shows nothing at, the rows' own errors being in each row.
  defp shown(changeset) do
    for {name, _value} <- changeset.params || %{},
        field = Enum.find(Map.keys(changeset.types), &(Atom.to_string(&1) == name)),
        not match?({:embed, _rows}, Map.get(changeset.types, field)),
        do: name
  end

  defp refusal_errors({:invalid, problems}, _at, sent, _command) when is_list(problems) do
    for {field, problem} <- Enum.reverse(problems) do
      {message, keys} = error(problem)

      if Atom.to_string(field) in sent,
        do: {field, {message, keys}},
        else: {@form_error, {message, keys ++ [field: field]}}
    end
  end

  defp refusal_errors(%Rejection{invariant: name}, at, _sent, command),
    do: [
      {Keyword.get(at, name, @form_error),
       {"was refused",
        validation: :rejected, invariant: name, label: refused_label(command, name)}}
    ]

  defp refusal_errors(_not_a_field, _at, _sent, _command), do: []

  # The rule's label for a changeset's struct: a command's struct is its contract's
  # `Commands.X`, so the contract is read off the module. A recorded event's or a query's
  # struct is refused on no rule, and has none.
  defp refused_label(command, name) do
    with [_ | _] = parts <- Module.split(command),
         ["Commands", _] <- Enum.take(parts, -2),
         contract = Module.concat(Enum.drop(parts, -2)),
         true <- Code.ensure_loaded?(contract),
         true <- function_exported?(contract, :__ehos_contract_model__, 0),
         %{kind: :contract} = model <- Model.fetch(contract),
         %{} = declaration <- command_declaration(model, command) do
      rule_label(model, declaration, name)
    else
      _not_a_command -> nil
    end
  end

  @doc """
  The label of the rule `rule`, as the contract states it, when the command refuses on
  it: an invariant of its unit, among them the one an `actor_is` or a lifecycle's `from:`
  refuses on, or a constraint of the command. `nil` for a name that is not among the
  command's `rejects:`.

  The command is given by its contract and its module, as `changeset/4` takes them, or
  by the capability `EhosContract.call/3` was given, with `contracts:` as `changeset/3`
  takes it. A page shows the label where it writes no message of its own for a
  rejection: it is the rule in the context's language, not a message written for the
  person refused. `refused/3` puts it on the error.

      EhosContract.Form.label(Billing.Contracts.Invoicing, Billing.Contracts.Invoicing.Commands.IssueInvoice, :issued_once)
      #=> "An invoice is issued once"

      EhosContract.Form.label({:command, "billing.issue_invoice"}, :issued_once)
      #=> "An invoice is issued once"

  Raises `ArgumentError` for a module that is not a command of the contract, a
  capability none of the contracts declares as a command, and a capability of another
  kind: only a command is refused on a rule.
  """
  @spec label({:command, String.t()}, atom()) :: String.t() | nil
  def label(capability, rule), do: label(capability, rule, [])

  @doc """
  `label/2`'s capability with `contracts:`, or the command by its contract and module.
  See `label/2`.
  """
  @spec label(module(), module(), atom()) :: String.t() | nil
  @spec label({:command, String.t()}, atom(), keyword()) :: String.t() | nil
  def label({:command, name}, rule, opts) when is_binary(name) and is_atom(rule) do
    contracts = Keyword.get_lazy(opts, :contracts, &EhosContract.Registry.contracts/0)

    case Dispatcher.route(contracts, :command, name) do
      {:ok, model, declaration} ->
        rule_label(model, declaration, rule)

      {:error, :not_found} ->
        raise ArgumentError, "no contract among those given declares command #{inspect(name)}"
    end
  end

  def label({kind, name}, _rule, _opts) when is_binary(name) do
    raise ArgumentError,
          "only a command is refused on a rule, and #{inspect({kind, name})} is not one"
  end

  def label(contract, command, rule) when is_atom(contract) and is_atom(rule) do
    model = contract!(contract)

    declaration =
      command_declaration(model, command) ||
        raise ArgumentError,
              "#{inspect(command)} is not a command of #{inspect(model.module)}"

    rule_label(model, declaration, rule)
  end

  defp command_declaration(model, module),
    do: Enum.find(model.commands, &(Model.module_for(model, :command, &1.name) == module))

  # A name is unique among what a command rejects on: its unit's invariants, and its own
  # constraints, which never take an invariant's name (A3, A7).
  defp rule_label(model, declaration, rule) do
    if rule in declaration.rejects do
      unit = Enum.find(model.units, &(&1.name == declaration.unit))

      # The model leaves out an empty list of either.
      rules = Map.get(declaration, :constraints, []) ++ Map.get(unit, :invariants, [])

      Enum.find_value(rules, fn
        %{name: ^rule, label: label} -> label
        _other -> nil
      end)
    end
  end

  defp at!(command, at) do
    known = command |> struct() |> Map.keys()

    unless Keyword.keyword?(at) and Enum.all?(Keyword.values(at), &(&1 in known)) do
      raise ArgumentError,
            "at: takes a keyword list from a rule's name to a field of #{inspect(command)}, " <>
              "not #{inspect(at)}"
    end

    at
  end

  # One field, read as dispatch reads it: decoded from what the form sent, then held to its
  # domain value's invariants.
  defp read(field, params, values, domain) do
    case Codec.decode([field], params, values, form: true) do
      {:ok, %{} = decoded} ->
        case Codec.problems([field], decoded, values, domain) do
          [] -> {:ok, Map.fetch!(decoded, field.name)}
          [{_name, problem} | _] -> {:error, problem}
        end

      {:error, [{_name, problem} | _]} ->
        {:error, problem}
    end
  end

  defp error(:required), do: {"can't be blank", validation: :required}
  defp error(:type), do: {"is invalid", validation: :type}
  defp error({:invariant, name}), do: {"is invalid", validation: :invariant, invariant: name}
  defp error(:unknown), do: {"does not exist", validation: :unknown}
  # The engine's, never a person's: a field the host supplies or the engine generates sent anyway.
  defp error(problem) when problem in [:generated, :supplied],
    do: {"is invalid", validation: problem}

  # What dispatch gives rather than the caller: the host's supplied fields, and a generated
  # identity of a unit the command creates. The OpenAPI document and the assistant document
  # leave the same fields out of what a request sends (#713).
  @doc false
  @spec excluded(map(), map()) :: [atom()]
  def excluded(model, declaration) do
    supplied = declaration.fields |> Supplier.fields() |> Enum.map(& &1.name)

    case unit(model, declaration) do
      %{generated: generated, identity: identity} when generated != nil ->
        if Map.get(declaration, :creates, false), do: identity ++ supplied, else: supplied

      _other ->
        supplied
    end
  end

  defp identity(model, declaration) do
    case unit(model, declaration) do
      %{identity: identity} -> identity
      _boundary -> []
    end
  end

  # A query addresses no unit, and has no identity.
  defp unit(model, declaration),
    do: Enum.find(model.units, &(&1.name == Map.get(declaration, :unit, :none)))

  # A field's type in the changeset: an embed for a domain value with fields, which is what
  # `inputs_for` asks for, though no schema stands behind it and nothing is cast through it.
  defp field_type(field, values) do
    case EctoTypes.shape(field.type, values) do
      {cardinality, _value} ->
        {:embed,
         %Ecto.Embedded{cardinality: cardinality, field: field.name, related: __MODULE__.Row}}

      :flat ->
        EctoTypes.of(field.type, values)
    end
  end

  # A form keyed by atoms, from a test or the page's own code, as a form's would be.
  defp stringified(params), do: Map.new(params, fn {key, value} -> {to_string(key), value} end)

  defp data!(command, data) when is_map(data) do
    known = command |> struct() |> Map.keys()

    case Map.keys(data) -- known do
      [] ->
        struct(command, data)

      unknown ->
        raise ArgumentError,
              "data: names #{inspect(unknown)}, which #{inspect(command)} does not have"
    end
  end

  @doc false
  # The checks `changeset/4` makes of `data:`, for `EhosContract.call/3`, which takes the same
  # `data:` (#589): a field `declaration` has, no identity dispatch generates, all of an identity
  # of several fields or none, and each value of its field's type. Raises by the field's name.
  @spec check_data!(Model.t(), map(), map()) :: :ok
  def check_data!(model, declaration, data) do
    known = Enum.map(declaration.fields, & &1.name)

    case Map.keys(data) -- known do
      [] ->
        :ok

      unknown ->
        raise ArgumentError,
              "data: names #{inspect(unknown)}, which #{declaration.name} does not have"
    end

    fixed = for field <- identity(model, declaration), Map.get(data, field) != nil, do: field
    excluded = excluded(model, declaration)
    data_fits!(model, declaration, data, Codec.values(model.domain), excluded, fixed)
  end

  # The page's data, held to what dispatch will hold the command to, so its mistakes fail
  # here, by the field's name and never its value, rather than as a refusal at a field the
  # person has no input for.
  defp data_fits!(model, declaration, given, values, excluded, fixed) do
    identity = identity(model, declaration)
    present = for {name, value} <- given, value != nil, do: name

    generated = Enum.filter(identity, &(&1 in excluded and &1 in present))
    if generated != [], do: bad_data!(generated, "an identity dispatch generates")

    if fixed != [] and fixed != identity,
      do: bad_data!(identity -- fixed, "the rest of an identity of several fields")

    fields = Enum.filter(declaration.fields, &(&1.name in present))

    case Codec.problems(fields, Map.new(given), values, model.domain) do
      [] ->
        :ok

      problems ->
        bad_data!(Keyword.keys(problems), "a value its field's type and invariants allow")
    end
  end

  defp bad_data!(fields, what),
    do: raise(ArgumentError, "data: needs #{what}, for #{inspect(fields)}")

  defp contract!(contract) do
    case Model.fetch(contract) do
      %{kind: :contract, units: _} = model -> model
      %{module: module} -> raise ArgumentError, "#{inspect(module)} is not a contract"
    end
  end

  # The declaration whose struct `module` is: a command, an event an actor records, or a
  # query, whose params are its fields here.
  defp declaration!(model, module) do
    Enum.find(model.commands, &(Model.module_for(model, :command, &1.name) == module)) ||
      Enum.find(model.events, fn event ->
        event.recorded_by != [] and Model.module_for(model, :event, event.name) == module
      end) ||
      Enum.find_value(model.queries, fn query ->
        if Model.module_for(model, :query, query.name) == module,
          do: Map.put(query, :fields, query.params)
      end) ||
      raise ArgumentError,
            "#{inspect(module)} is not a command, a recorded event or a query of " <>
              inspect(model.module)
  end
end

defmodule EhosContract.Form.Row do
  # What `Phoenix.HTML.FormData` builds a row from when a form has none of a value's yet,
  # through `Ecto.Changeset.change/1`, which asks a schema's types of `__changeset__/0`: a
  # row with no fields, so every input of it is empty.
  @moduledoc false
  defstruct []

  @doc false
  @spec __changeset__() :: %{}
  def __changeset__, do: %{}
end
