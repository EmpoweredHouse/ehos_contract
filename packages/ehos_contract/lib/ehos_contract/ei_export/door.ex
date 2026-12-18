defmodule EhosContract.EiExport.Door do
  # The export's door (#808): one page of a read model's rows for EHOS's reader, as
  # `EhosContract.EiExport` documents it. `EhosContract.call/3` hands it the query
  # `ehos_export`, and `EhosContract.Plug` answers its result.
  #
  # The order of a call: an actor with a credential; the export's capability, before the
  # view is looked up, so a caller without it learns nothing of the views; the view; the
  # Authorizer, outside any transaction, with the view as the scope; then what was
  # asked; then the page, in one short transaction. The page locks the read model's
  # subscription row FOR KEY SHARE: `rebuild/2` takes it FOR UPDATE before it resets the
  # rows, so no reset runs while a page is read, and a page that waits for one reads
  # `rebuilding` after it. A step of a runner takes the row FOR NO KEY UPDATE, which a
  # page does not hold off. An ordered read model that sends personal data is not served
  # while an erasure it has not taken lies in the log, since its rows would still hold
  # what the erasure removes.
  #
  # A read model marked `ei: :document` is also read as documents: each row with its
  # title, its label and each field it sends with the field's label, an enum's value as
  # its member's label, and a reference to a row of a document view the reader may read
  # as that row's title, unless the reference leaves as a pseudonym. The page locks each
  # such view's subscription row too, in the order of their names, after its own.
  @moduledoc false

  import Ecto.Query

  require Logger

  alias EhosContract.{Actor, Authorizer, Codec, Event, Implementations, Model, Personal}
  alias EhosContract.{Registry, Subscription}
  alias EhosContract.EiExport.{Document, Fields}

  @default_limit 500
  @max_limit 1000
  # What a page carries, its rows as JSON, and always at least one.
  @budget 1_048_576
  # A page holds its subscription rows while it reads; an inline rebuild waits for them
  # holding the append lock, so a page that has not finished its reads in its time gives
  # way, and one that waits for a lock gives way sooner. Either answers `busy`. Each
  # statement gets what is left of the page's time, below Ecto's default query timeout of
  # 15 seconds, so that the database cancels it before the pool gives up on the
  # connection.
  @page_timeout 10_000
  @lock_timeout 2_000

  @doc false
  @spec call(term(), keyword()) :: {:ok, map()} | {:error, EhosContract.EiExport.reason()}
  def call(input, opts) do
    with {:ok, actor} <- credential(Keyword.get(opts, :actor)),
         :ok <- holds(actor),
         {:ok, view, model, consumer} <- view(input, opts),
         :ok <- Authorizer.run(actor, request(view, model)),
         {:ok, kind} <- kind(input, view),
         {:ok, limit} <- limit(input),
         {:ok, cursor} <- cursor(input, view, model, consumer) do
      targets = if kind == :documents, do: targets(actor, view, model, opts), else: nil
      page(view, model, consumer, limit, cursor, kind, targets)
    end
  end

  defp credential(%Actor{kind: :credential} = actor), do: {:ok, actor}
  defp credential(_none_or_not_a_credential), do: {:error, :no_actor}

  defp holds(actor) do
    if MapSet.member?(actor.capabilities, EhosContract.EiExport.capability()) do
      :ok
    else
      Logger.info(
        "ehos_contract refused the export of a read model to a credential without " <>
          EhosContract.EiExport.capability()
      )

      {:error, :missing_capability}
    end
  end

  defp request(view, model) do
    %Authorizer.Request{
      kind: :query,
      capability: EhosContract.EiExport.capability(),
      contract: model.module,
      contract_id: model.id,
      version: model.version,
      scope: {"view", view.name}
    }
  end

  # An exportable read model of a contract the caller serves and the application
  # configures, by its table.
  defp view(%{"view" => name}, opts) when is_binary(name) do
    configured = Registry.contracts()
    served = Keyword.get(opts, :contracts, configured)

    found =
      Enum.find_value(served, fn contract ->
        model = Model.fetch(contract)

        with true <- contract in configured or model.module in configured,
             %{} = read_model <- Enum.find(model.read_models, &(Map.get(&1, :table) == name)),
             %{exportable: true} = view <- view_of(model, read_model, configured),
             %{} = consumer <-
               Implementations.consumer("#{model.id}:read_model:#{read_model.name}") do
          {view, model, consumer}
        else
          _other -> nil
        end
      end)

    case found do
      {view, model, consumer} -> {:ok, view, model, consumer}
      nil -> {:error, :not_found}
    end
  end

  defp view(_input, _opts), do: {:error, :not_found}

  # As it is served: a view the compiler's check would refuse is not exportable, and a
  # title it would refuse is not shown, since a host may compile without that check.
  defp view_of(model, read_model, configured) do
    scope = Fields.scope(Model.fetch(model.domain), siblings(model, configured))
    Fields.served(Fields.view(model, read_model, scope), Enum.map(configured, &Model.fetch/1))
  end

  defp siblings(model, configured),
    do: for(c <- configured, m = Model.fetch(c), m.domain == model.domain, do: m)

  # Every view is read as rows; one marked `ei: :document` as documents too.
  defp kind(input, view) do
    case Map.get(input, "kind", "rows") do
      "rows" -> {:ok, :rows}
      "documents" when view.document -> {:ok, :documents}
      _other -> {:error, :invalid_kind}
    end
  end

  # The document views whose titles a reference may show, by the referent they are
  # keyed by (one each, P9): of the domain, served and configured as the view is, and
  # among the views the reader may read, so that a title never shows it a view it may not.
  defp targets(actor, page_view, model, opts) do
    configured = Registry.contracts()
    served = Keyword.get(opts, :contracts, configured)

    siblings =
      for c <- served,
          m = Model.fetch(c),
          c in configured or m.module in configured,
          m.domain == model.domain,
          do: m

    granted = Authorizer.granted(actor, EhosContract.EiExport.capability(), "view")
    named = referents(page_view)

    # Each view the page takes titles from is read for the actor as the page is, so the
    # host's Authorizer decides on it and records it. A view with no title to show is
    # not one.
    for view <- Fields.views(Model.fetch(model.domain), siblings),
        view.document and view.exportable and view.title != nil and view.name in granted,
        referent = Fields.keyed_by(view),
        referent in named,
        owner = Enum.find(siblings, &(&1.id == view.contract)),
        consumer = Implementations.consumer("#{owner.id}:read_model:#{view.read_model}"),
        consumer != nil,
        Authorizer.run(actor, request(view, owner)) == :ok,
        into: %{},
        do: {referent, %{view: view, model: owner, consumer: consumer}}
  end

  # What the references a view sends unchanged, outside its key, refer to: the views
  # whose titles its documents can show.
  defp referents(view) do
    view.fields
    |> Enum.filter(&(&1.tree != nil and &1.name not in view.key))
    |> Enum.reduce(MapSet.new(), &MapSet.union(&2, referents_of(&1.tree)))
  end

  defp referents_of(%{kind: :leaf, refers_to: referent, pseudonym: nil}) when referent != nil,
    do: MapSet.new([referent])

  defp referents_of(%{kind: :list, items: items}), do: referents_of(items)

  defp referents_of(%{kind: :composite, members: members}),
    do: Enum.reduce(members, MapSet.new(), &MapSet.union(&2, referents_of(&1.tree)))

  defp referents_of(_tree), do: MapSet.new()

  defp limit(input), do: limit_of(Map.get(input, "limit"))

  defp limit_of(nil), do: {:ok, @default_limit}
  defp limit_of(n) when is_integer(n) and n in 1..@max_limit, do: {:ok, n}

  defp limit_of(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} -> limit_of(n)
      _other -> {:error, :invalid_limit}
    end
  end

  defp limit_of(_other), do: {:error, :invalid_limit}

  # A cursor is `[format, version, key]`, the key in the log's form, as JSON in
  # base64url: opaque to the reader, which only sends it back.
  defp cursor(%{"cursor" => text}, view, model, consumer) when text != nil do
    with {:ok, format, version, key} <- decoded(text),
         :ok <- current(format, version, view, consumer),
         do: key_values(view, model, key)
  end

  defp cursor(_input, _view, _model, _consumer), do: {:ok, nil}

  defp decoded(text) when is_binary(text) do
    with {:ok, json} <- Base.url_decode64(text, padding: false),
         {:ok, [format, version, key]} when is_list(key) <- Jason.decode(json) do
      {:ok, format, version, key}
    else
      _malformed -> {:error, :invalid_cursor}
    end
  end

  defp decoded(_other), do: {:error, :invalid_cursor}

  # A cursor of another format, or of another version of the read model's code, names
  # a place in rows that may no longer be in that order.
  defp current(format, version, view, consumer) do
    if format == Document.format(view) and version == consumer.version,
      do: :ok,
      else: {:error, :format_changed}
  end

  # The key's values, decoded as a request's are, with the codec's guards on text and
  # integers: a cursor the reader altered is refused, never queried.
  defp key_values(view, model, key) do
    fields = key_fields(view, model)

    with true <- length(key) == length(fields),
         {:ok, decoded} <-
           Codec.decode(
             fields,
             Map.new(Enum.zip(Enum.map(fields, &Atom.to_string(&1.name)), key)),
             Codec.values(model.domain)
           ) do
      {:ok, Enum.map(fields, &Map.fetch!(decoded, &1.name))}
    else
      _invalid -> {:error, :invalid_cursor}
    end
  end

  defp key_fields(view, model) do
    read_model = read_model(view, model)
    for name <- view.key, do: Enum.find(read_model.fields, &(&1.name == name))
  end

  defp read_model(view, model), do: Enum.find(model.read_models, &(&1.name == view.read_model))

  # A page reads of each row only the fields that leave. It reads one row more than it
  # serves, to know whether there is a next page, and encodes only the rows it serves.
  defp page(view, model, consumer, limit, cursor, kind, targets) do
    repo = EhosContract.Config.fetch!(:repo)
    read_model = read_model(view, model)
    row = row_module(model, read_model)
    leaving = for f <- view.fields, f.tree != nil, do: f.name
    fields = Enum.filter(read_model.fields, &(&1.name in leaving))
    values = Codec.values(model.domain)

    read =
      transaction(repo, fn deadline ->
        with :ok <- ready(repo, view, consumer, deadline),
             :ok <- left(repo, deadline),
             rows = repo.all(rows(repo, row, view.key, cursor, limit + 1, leaving)),
             logs = for(r <- Enum.take(rows, limit), do: Codec.encode(fields, r, values)),
             {:ok, titles} <- titles(repo, view, logs, targets, deadline) do
          {:ok, {logs, length(rows) > limit, titles}}
        end
      end)

    with {:ok, {logs, more?, titles}} <- read do
      {:ok, answer(view, model, consumer, logs, more?, kind, titles)}
    end
  end

  # The page's transaction, bounded as a whole: a page past its time, or a lock not had
  # in time, is a read model busy now, which the reader asks again later. Called in a
  # caller's transaction, it runs in that one. A page only reads, so it answers without
  # a rollback, which there would abort the caller's transaction, and it sets the
  # caller's limits back. A statement the database cancels aborts it, as any error does.
  defp transaction(repo, fun) do
    limits = if repo.in_transaction?(), do: limits(repo)

    {:ok, result} =
      repo.transaction(fn ->
        :ok = configure(repo, "lock_timeout", Integer.to_string(@lock_timeout))
        result = fun.(System.monotonic_time(:millisecond) + @page_timeout)
        :ok = set_back(repo, limits)
        result
      end)

    result
  rescue
    error in Postgrex.Error ->
      if error.postgres[:code] in [:query_canceled, :lock_not_available],
        do: {:error, {:not_ready, :busy}},
        else: reraise(error, __STACKTRACE__)
  end

  defp limits(repo) do
    %{rows: [[statement, lock]]} =
      repo.query!(
        "SELECT current_setting('statement_timeout'), current_setting('lock_timeout')",
        [],
        log: false
      )

    {statement, lock}
  end

  defp set_back(_repo, nil), do: :ok

  defp set_back(repo, {statement, lock}) do
    :ok = configure(repo, "statement_timeout", statement)
    configure(repo, "lock_timeout", lock)
  end

  # Before each statement of a page: what is left of the page's time.
  defp left(repo, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 1)
    configure(repo, "statement_timeout", Integer.to_string(left))
  end

  defp configure(repo, setting, value) do
    repo.query!("SELECT set_config($1, $2, true)", [setting, value], log: false)
    :ok
  end

  defp row_module(model, read_model),
    do: Module.concat(Model.module_for(model, :read_model, read_model.name), Row)

  defp ready(repo, view, consumer, deadline) do
    :ok = left(repo, deadline)

    case Subscription.state(repo, consumer, lock: :key_share) do
      {:ready, record} ->
        if forgetting?(repo, view, consumer, record, deadline),
          do: {:error, {:not_ready, :forgetting}},
          else: :ok

      {state, _record} ->
        {:error, {:not_ready, state}}
    end
  end

  # An ordered read model takes an erasure after the log holds it. Until it has, a row
  # can still hold what the erasure removes; an inline one takes it in the transaction
  # that appends it.
  defp forgetting?(_repo, _view, %{delivery: :in_transaction}, _record, _deadline), do: false
  defp forgetting?(_repo, _view, _consumer, nil, _deadline), do: false

  # One that takes no erasure, since its events carry no personal data, has none to wait
  # for, and its position never passes one.
  defp forgetting?(repo, view, consumer, record, deadline) do
    takes? = Map.has_key?(consumer.callbacks, Personal.erased_type())

    if takes? and Enum.any?(view.fields, &(&1.tree != nil and &1.personal)) do
      :ok = left(repo, deadline)

      erased =
        repo.one(
          from(e in Event, where: e.type == ^Personal.erased_type(), select: max(e.position)),
          log: false
        )

      erased != nil and erased > record.position
    else
      false
    end
  end

  # The rows after `cursor` in the key's order. The key's fields are never `NULL` (P6).
  defp rows(repo, row, key, cursor, limit, leaving) do
    query =
      from(r in row,
        order_by: ^Enum.map(key, &{:asc, &1}),
        limit: ^limit,
        select: struct(r, ^leaving)
      )

    if cursor == nil,
      do: query,
      else: where(query, ^after_key(repo, row, Enum.zip(key, cursor)))
  end

  # `(k1, …, kn) > (v1, …, vn)`: a row comparison, which an index on the key reads as a
  # range, so that a late page does not read the table from its start. A fragment casts
  # nothing, so its values are dumped as the table holds them. A key of more than four
  # fields is written out, k1 > v1, or k1 = v1 and k2 > v2, and so on, behind k1 >= v1.
  defp after_key(_repo, _row, [{k, v}]), do: dynamic([r], field(r, ^k) > ^v)

  defp after_key(repo, row, pairs) when length(pairs) <= 4 do
    case Enum.map(pairs, fn {name, value} -> {name, dump(repo, row, name, value)} end) do
      [{k1, v1}, {k2, v2}] ->
        dynamic([r], fragment("(?, ?) > (?, ?)", field(r, ^k1), field(r, ^k2), ^v1, ^v2))

      [{k1, v1}, {k2, v2}, {k3, v3}] ->
        dynamic(
          [r],
          fragment(
            "(?, ?, ?) > (?, ?, ?)",
            field(r, ^k1),
            field(r, ^k2),
            field(r, ^k3),
            ^v1,
            ^v2,
            ^v3
          )
        )

      [{k1, v1}, {k2, v2}, {k3, v3}, {k4, v4}] ->
        dynamic(
          [r],
          fragment(
            "(?, ?, ?, ?) > (?, ?, ?, ?)",
            field(r, ^k1),
            field(r, ^k2),
            field(r, ^k3),
            field(r, ^k4),
            ^v1,
            ^v2,
            ^v3,
            ^v4
          )
        )
    end
  end

  defp after_key(_repo, _row, [{k1, v1} | _] = pairs) do
    written_out =
      pairs
      |> Enum.with_index()
      |> Enum.map(fn {{name, value}, i} ->
        pairs
        |> Enum.take(i)
        |> Enum.reduce(dynamic([r], field(r, ^name) > ^value), fn {equal, v}, acc ->
          dynamic([r], field(r, ^equal) == ^v and ^acc)
        end)
      end)
      |> Enum.reduce(fn condition, acc -> dynamic(^acc or ^condition) end)

    dynamic([r], field(r, ^k1) >= ^v1 and ^written_out)
  end

  defp dump(repo, row, name, value) do
    {:ok, dumped} = Ecto.Type.adapter_dump(repo.__adapter__(), row.__schema__(:type, name), value)
    dumped
  end

  # --- the titles a page of documents shows ----------------------------------------

  # Rows: nothing is shown as a title. Documents with no view to take titles from: every
  # reference stays the id.
  defp titles(_repo, _view, _logs, nil, _deadline), do: {:ok, nil}
  defp titles(_repo, _view, _logs, targets, _deadline) when targets == %{}, do: {:ok, %{}}

  # For each document view a reference of the page's rows names, in the order of their
  # names, its subscription row locked as the page's own, the title of each row referred
  # to.
  defp titles(repo, view, logs, targets, deadline) do
    exported = Enum.filter(view.fields, &(&1.tree != nil))

    wanted =
      for log <- logs,
          f <- exported,
          f.name not in view.key,
          {referent, id} <- references(f.tree, Map.fetch!(log, Atom.to_string(f.name))),
          Map.has_key?(targets, referent),
          reduce: %{} do
        acc -> Map.update(acc, referent, MapSet.new([id]), &MapSet.put(&1, id))
      end

    wanted
    |> Enum.sort_by(fn {referent, _ids} -> targets[referent].view.name end)
    |> Enum.reduce_while({:ok, %{}}, fn {referent, ids}, {:ok, acc} ->
      case target_titles(repo, targets[referent], MapSet.to_list(ids), deadline) do
        {:ok, found} -> {:cont, {:ok, Map.put(acc, referent, found)}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  # Each reference a value holds that leaves as it is, as `{referent, id}`.
  defp references(_tree, nil), do: []

  defp references(%{kind: :leaf, refers_to: referent, pseudonym: nil}, id) when referent != nil,
    do: [{referent, id}]

  defp references(%{kind: :leaf}, _value), do: []

  defp references(%{kind: :list, items: items}, values) when is_list(values),
    do: Enum.flat_map(values, &references(items, &1))

  defp references(%{kind: :composite, members: members}, %{} = value),
    do: Enum.flat_map(members, &references(&1.tree, Map.get(value, Atom.to_string(&1.name))))

  defp references(_tree, _value), do: []

  # The titles of a document view's rows by their key, in the log's form.
  defp target_titles(repo, %{view: view, model: model, consumer: consumer}, ids, deadline) do
    with :ok <- ready(repo, view, consumer, deadline) do
      read_model = read_model(view, model)
      [key] = key_fields(view, model)
      values = Codec.values(model.domain)
      title = Enum.find(view.fields, &(&1.name == view.title))

      # Decoded as the key field, so that the query compares like with like; an id the
      # field could not hold names no row.
      decoded =
        for id <- ids,
            {:ok, map} <- [Codec.decode([key], %{Atom.to_string(key.name) => id}, values)],
            do: Map.fetch!(map, key.name)

      found =
        if title == nil or decoded == [] do
          %{}
        else
          :ok = left(repo, deadline)

          names = Enum.uniq([key.name, title.name])
          fields = Enum.filter(read_model.fields, &(&1.name in names))

          for r <-
                repo.all(
                  from(r in row_module(model, read_model),
                    where: field(r, ^key.name) in ^decoded,
                    select: struct(r, ^names)
                  )
                ),
              log = Codec.encode(fields, r, values),
              shown = shown(title.tree, Map.get(log, Atom.to_string(title.name)), nil),
              shown != nil,
              into: %{},
              do: {Map.fetch!(log, Atom.to_string(key.name)), shown}
        end

      {:ok, found}
    end
  end

  # --- the answer -----------------------------------------------------------------

  # Rows are put in the page one at a time, until the next would pass the budget.
  defp answer(view, model, consumer, logs, more?, kind, titles) do
    exported = Enum.filter(view.fields, &(&1.tree != nil))
    key_fields = key_fields(view, model)

    {kept, _bytes} =
      Enum.reduce_while(logs, {[], 0}, fn log, {kept, bytes} ->
        key = for f <- key_fields, do: Map.fetch!(log, Atom.to_string(f.name))

        out =
          case kind do
            :rows -> row(key, exported, log)
            :documents -> document(view, key, exported, log, titles)
          end

        size = IO.iodata_length(Jason.encode_to_iodata!(out))

        if kept != [] and bytes + size > @budget,
          do: {:halt, {kept, bytes}},
          else: {:cont, {[{out, key} | kept], bytes + size}}
      end)

    kept = Enum.reverse(kept)
    more? = more? or length(kept) < length(logs)
    format = Document.format(view)

    %{
      :format => format,
      kind => Enum.map(kept, &elem(&1, 0)),
      :next =>
        if(more?, do: next_cursor(format, consumer.version, kept |> List.last() |> elem(1)))
    }
  end

  defp row(key, exported, log) do
    %{
      "key" => key,
      "values" =>
        Map.new(exported, fn f ->
          {Atom.to_string(f.name), projected(f.tree, Map.fetch!(log, Atom.to_string(f.name)))}
        end)
    }
  end

  defp document(view, key, exported, log, titles) do
    title = Enum.find(exported, &(&1.name == view.title))

    %{
      "key" => key,
      "title" =>
        if(title, do: shown(title.tree, Map.fetch!(log, Atom.to_string(title.name)), nil)),
      "label" => view.label,
      "attributes" =>
        for f <- exported do
          %{
            "field" => Atom.to_string(f.name),
            "label" => f.label,
            "type" => type_name(f.tree),
            "value" =>
              shown(
                f.tree,
                Map.fetch!(log, Atom.to_string(f.name)),
                if(f.name in view.key, do: nil, else: titles)
              )
          }
        end
    }
  end

  defp type_name(%{kind: :leaf, type: {:enum, _members}}), do: "enum"
  defp type_name(%{kind: :leaf, type: type}), do: Atom.to_string(type)
  defp type_name(%{kind: :list}), do: "list"
  defp type_name(%{kind: :composite}), do: "object"

  # A value as a document shows it: what leaves of it, an enum's value as its member's
  # label, and a reference that leaves as it is as the title of the row it refers to,
  # when a document view the reader may read holds one. A document's key and title are
  # shown as they are (`titles` is `nil`): they are the document's own.
  defp shown(_tree, nil, _titles), do: nil

  defp shown(%{kind: :leaf, type: {:enum, members}}, value, _titles) do
    Enum.find_value(members, value, fn
      {name, label} -> if Atom.to_string(name) == value, do: label
      _name -> nil
    end)
  end

  defp shown(%{kind: :leaf, refers_to: referent, pseudonym: nil}, value, %{} = titles)
       when referent != nil,
       do: titles |> Map.get(referent, %{}) |> Map.get(value, value)

  defp shown(%{kind: :leaf}, value, _titles), do: value

  defp shown(%{kind: :list, items: items}, values, titles) when is_list(values),
    do: Enum.map(values, &shown(items, &1, titles))

  defp shown(%{kind: :composite, members: members}, %{} = value, titles) do
    Map.new(members, fn m ->
      name = Atom.to_string(m.name)
      {name, shown(m.tree, Map.get(value, name), titles)}
    end)
  end

  defp next_cursor(format, version, key),
    do: [format, version, key] |> Jason.encode!() |> Base.url_encode64(padding: false)

  # Only what leaves: a value's members the resolver kept, into lists.
  defp projected(_tree, nil), do: nil
  defp projected(%{kind: :leaf}, value), do: value

  defp projected(%{kind: :list, items: items}, values) when is_list(values),
    do: Enum.map(values, &projected(items, &1))

  defp projected(%{kind: :composite, members: members}, %{} = value) do
    Map.new(members, fn m ->
      name = Atom.to_string(m.name)
      {name, projected(m.tree, Map.get(value, name))}
    end)
  end
end
