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
  # A read model marked `ei: :document` or `ei: :transcript` is also read as documents:
  # each row with its title, its label and each field it sends with the field's label, an
  # enum's value as its member's label, and a reference to a row of a document view the
  # reader may read as that row's title, unless the reference leaves as a pseudonym. The
  # page is the same for both marks: which it is, only the export document says. It locks each
  # such view's subscription row too, in the order of their names, after its own.
  #
  # A read by changes (#808) reads the record of changes that
  # `EhosContract.Migrations.record_changes/2` keeps: the rows dated at or after `since`
  # and the keys that left since then. Its first page gives `read_at`, the date the
  # reader sends back next time, and it must be safe to send back: no change the read
  # cannot see may have an earlier date. Rows are dated by `clock_timestamp()` when they
  # are written, and a writer holds `ROW EXCLUSIVE` on the table from its first write to
  # its commit, which releases it after the commit is visible. So the first page reads
  # the clock, then looks in `pg_locks` for another transaction that holds the table to
  # write, each in a statement of its own; while one does, it reads both again, for up
  # to 2 seconds, and then gives way. It never makes a writer wait. Its rows come after,
  # in statements with later snapshots, which see every write dated before `read_at`.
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
  # How long the keys of rows that left are kept, at the least. A read by changes from an
  # earlier date is answered `unknown_since`, so the reader reads the view whole. The first
  # page of a read deletes at most `@purged` of the older keys, and none that a writer
  # holds now: a view nobody read for long drains over several reads, while fewer than
  # `@purged` of its rows leave between two reads. The purge never
  # waits for a writer; a writer that removes one of those keys again waits for the
  # purge's short transaction.
  @kept_days 14
  @purged 10_000

  # Whether a transaction other than this one holds the table to write: any row it
  # inserted, updated or deleted, or a `TRUNCATE`. A prepared transaction has no `pid`.
  @writing """
  SELECT EXISTS (
    SELECT 1 FROM pg_catalog.pg_locks
    WHERE locktype = 'relation'
      AND database = (SELECT oid FROM pg_catalog.pg_database
                      WHERE datname = pg_catalog.current_database())
      AND relation = pg_catalog.to_regclass(pg_catalog.quote_ident($1))
      AND mode IN ('RowExclusiveLock', 'AccessExclusiveLock')
      AND granted
      AND pid IS DISTINCT FROM pg_catalog.pg_backend_pid()
  )
  """

  @doc false
  @spec call(term(), keyword()) :: {:ok, map()} | {:error, EhosContract.EiExport.reason()}
  def call(input, opts) do
    with {:ok, actor} <- credential(Keyword.get(opts, :actor)),
         :ok <- holds(actor),
         {:ok, view, model, consumer} <- view(input, opts),
         :ok <- Authorizer.run(actor, request(view, model)),
         {:ok, kind} <- kind(input, view),
         {:ok, limit} <- limit(input),
         {:ok, since} <- since(input, kind),
         {:ok, cursor} <- cursor(input, kind, view, model, consumer) do
      targets = if kind == :documents, do: targets(actor, view, model, opts), else: nil
      page(view, model, consumer, limit, cursor, kind, targets, since)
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

  # Every view is read as rows; one marked `ei: :document` or `ei: :transcript` as documents
  # too.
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

  # The date of an earlier read, on the first page of a read of rows: a later page has
  # it in its cursor.
  defp since(input, kind) do
    case {Map.get(input, "since"), kind, Map.get(input, "cursor")} do
      {nil, _kind, _cursor} -> {:ok, nil}
      {text, :rows, nil} -> instant(text, :invalid_since)
      _documents_or_beside_a_cursor -> {:error, :invalid_since}
    end
  end

  # An RFC 3339 instant, with its offset.
  defp instant(text, refusal) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> {:ok, at}
      _invalid -> {:error, refusal}
    end
  end

  defp instant(_other, refusal), do: {:error, refusal}

  # A cursor is `[format, version, key, read_at, since]`, the key in the log's form, as
  # JSON in base64url: opaque to the reader, which only sends it back. `read_at` is the
  # date the read's first page gave, and `since` the date it reads changes since; either
  # is `nil` in a whole read. A read by changes is a read of rows: its cursor sent for
  # documents would serve the changed rows alone, as if they were all.
  defp cursor(%{"cursor" => text}, kind, view, model, consumer) when text != nil do
    with {:ok, format, version, key, read_at, since} <- decoded(text),
         :ok <- read_of(kind, since),
         :ok <- current(format, version, view, consumer),
         {:ok, values} <- key_values(view, model, key) do
      {:ok, %{key: values, read_at: read_at, since: since}}
    end
  end

  defp cursor(_input, _kind, _view, _model, _consumer), do: {:ok, nil}

  defp read_of(:documents, %DateTime{}), do: {:error, :invalid_cursor}
  defp read_of(_kind, _since), do: :ok

  defp decoded(text) when is_binary(text) do
    with {:ok, json} <- Base.url_decode64(text, padding: false),
         {:ok, [format, version, key, read_at, since]} when is_list(key) <- Jason.decode(json),
         {:ok, _at} <- date(read_at),
         {:ok, since} <- date(since) do
      {:ok, format, version, key, read_at, since}
    else
      _malformed -> {:error, :invalid_cursor}
    end
  end

  defp decoded(_other), do: {:error, :invalid_cursor}

  defp date(nil), do: {:ok, nil}
  defp date(text), do: instant(text, :invalid_cursor)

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

  defp page(view, model, consumer, limit, cursor, kind, targets, since) do
    repo = EhosContract.Config.fetch!(:repo)

    page = %{
      view: view,
      model: model,
      consumer: consumer,
      limit: limit,
      after: cursor && cursor.key,
      targets: targets
    }

    with {:ok, opened} <- opening(repo, view, kind, cursor, since),
         {:ok, {items, more?, titles}} <- transaction(repo, &read(repo, page, opened, &1)) do
      {:ok, answer(view, model, consumer, items, more?, kind, titles, opened)}
    end
  end

  # A page reads of each row only the fields that leave. It reads one row more than it
  # serves, to know whether there is a next page, and encodes only the rows it serves.
  # A page of a read by changes also serves the keys that left, in one order with the
  # rows. It checks that the record answers its date before its rows, so that a cursor
  # never reads a table that keeps no record, and again after them.
  defp read(repo, page, opened, deadline) do
    %{view: view, model: model, limit: limit} = page
    read_model = read_model(view, model)
    row = row_module(model, read_model)
    leaving = for f <- view.fields, f.tree != nil, do: f.name
    fields = Enum.filter(read_model.fields, &(&1.name in leaving))
    keys = key_fields(view, model)
    values = Codec.values(model.domain)

    with :ok <- ready(repo, view, page.consumer, deadline),
         :ok <- recorded_since(repo, view, opened.since, deadline),
         :ok <- left(repo, deadline),
         found = found(repo, row, view, page.after, limit + 1, leaving, opened.since),
         :ok <- recorded_since(repo, view, opened.since, deadline),
         items =
           for({tag, r} <- Enum.take(found, limit), do: encoded(tag, r, fields, keys, values)),
         logs = for({:row, log} <- items, do: log),
         {:ok, titles} <- titles(repo, view, logs, page.targets, deadline) do
      {:ok, {items, length(found) > limit, titles}}
    end
  end

  defp encoded(:row, r, fields, _keys, values), do: {:row, Codec.encode(fields, r, values)}
  defp encoded(:removed, r, _fields, keys, values), do: {:removed, Codec.encode(keys, r, values)}

  # --- the date of a read ------------------------------------------------------------

  # The date a read gives and the date it reads changes since. The first page of a read
  # of rows takes both; a later page has them in its cursor. A read inside a caller's
  # transaction has no date: the caller's own writes, which this transaction sees and the
  # locks do not show, can still roll back.
  defp opening(repo, _view, _kind, %{} = cursor, _since) do
    if cursor.since != nil and repo.in_transaction?(),
      do: {:error, :unknown_since},
      else: {:ok, %{read_at: cursor.read_at, since: cursor.since}}
  end

  defp opening(repo, view, :rows, nil, since) do
    cond do
      not repo.in_transaction?() -> dated(repo, view.name, since)
      since == nil -> {:ok, %{read_at: nil, since: nil}}
      true -> {:error, :unknown_since}
    end
  end

  defp opening(_repo, _view, :documents, nil, nil), do: {:ok, %{read_at: nil, since: nil}}

  # While a writer holds the table, a read by changes gives way, and a whole read goes
  # on without a date, which the reader takes as a reason to read whole next time.
  defp dated(repo, table, since) do
    case clear(repo, table, System.monotonic_time(:millisecond) + @lock_timeout) do
      {:ok, read_at} -> record(repo, table, read_at, since)
      :busy when since == nil -> {:ok, %{read_at: nil, since: nil}}
      :busy -> {:error, {:not_ready, :busy}}
    end
  end

  # The clock, then the look at the locks, in two statements: a writer the look finds
  # no more has committed, and wrote its dates before the clock was read.
  defp clear(repo, table, deadline) do
    %{rows: [[read_at]]} = repo.query!("SELECT pg_catalog.clock_timestamp()", [], log: false)
    %{rows: [[writing?]]} = repo.query!(@writing, [table], log: false)

    cond do
      not writing? ->
        {:ok, read_at}

      System.monotonic_time(:millisecond) < deadline ->
        Process.sleep(20)
        clear(repo, table, deadline)

      true ->
        :busy
    end
  end

  # The view's record, in a short transaction of its own: whether it answers `since`,
  # and the date it gave out last, which a later `since` may not pass. A `since` later
  # than any date given out comes from another database, or from this one before a
  # restore: the record starts again, so that no reader goes on from a date the restore
  # undid. Keys that left more than 14 days ago are deleted, at most `@purged` of them,
  # and the record begins no earlier than that.
  defp record(repo, table, read_at, since) do
    cutoff = DateTime.add(read_at, -@kept_days, :day)

    transaction(repo, fn deadline ->
      :ok = left(repo, deadline)

      %{rows: rows} =
        repo.query!(
          "SELECT begins_at, last_read_at FROM ehos_contract_view_records " <>
            "WHERE view_table = $1 FOR UPDATE",
          [table],
          log: false
        )

      case rows do
        [] when since == nil ->
          {:ok, %{read_at: nil, since: nil}}

        [] ->
          {:error, :unknown_since}

        [[begins_at, last_read_at]] ->
          given(repo, table, read_at, since, cutoff, begins_at, last_read_at)
      end
    end)
  end

  defp given(repo, table, read_at, since, cutoff, begins_at, last_read_at) do
    cond do
      since != nil and (last_read_at == nil or later?(since, last_read_at)) ->
        repo.query!("SELECT ehos_contract_view_restart($1)", [table], log: false)
        {:error, :unknown_since}

      since != nil and not (later?(since, begins_at) and later?(since, cutoff)) ->
        {:error, :unknown_since}

      true ->
        repo.query!(
          "UPDATE ehos_contract_view_records " <>
            "SET last_read_at = greatest(last_read_at, $2), begins_at = greatest(begins_at, $3) " <>
            "WHERE view_table = $1",
          [table, read_at, cutoff],
          log: false
        )

        repo.query!(
          "DELETE FROM ehos_contract_removed_keys WHERE view_table = $1 AND key IN (" <>
            "SELECT key FROM ehos_contract_removed_keys " <>
            "WHERE view_table = $1 AND removed_at < $2 LIMIT #{@purged} FOR UPDATE SKIP LOCKED)",
          [table, cutoff],
          log: false
        )

        {:ok, %{read_at: DateTime.to_iso8601(read_at), since: since}}
    end
  end

  defp later?(a, b), do: DateTime.compare(a, b) == :gt

  # Around the rows of a read by changes. Before them: the table keeps a record that
  # answers `since`. After them: a `TRUNCATE`, a purge or a restart that the rows saw has
  # moved the record past `since` by now.
  defp recorded_since(_repo, _view, nil, _deadline), do: :ok

  defp recorded_since(repo, view, since, deadline) do
    :ok = left(repo, deadline)

    %{rows: rows} =
      repo.query!(
        "SELECT begins_at FROM ehos_contract_view_records WHERE view_table = $1",
        [view.name],
        log: false
      )

    with [[begins_at]] <- rows, true <- later?(since, begins_at) do
      :ok
    else
      _none_or_later -> {:error, :unknown_since}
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

  # Every row after the cursor, or of a read by changes those dated at or after `since`
  # and the keys that left since then and are not in the table now.
  defp found(repo, row, view, cursor, limit, leaving, nil),
    do: for(r <- repo.all(rows(repo, row, view.key, cursor, limit, leaving)), do: {:row, r})

  defp found(repo, row, view, cursor, limit, leaving, since) do
    %{columns: [_removed | columns], rows: rows} =
      repo.query!(
        changes(row, view, cursor, limit, leaving),
        changes_params(repo, row, view, cursor, since),
        log: false
      )

    for [removed? | values] <- rows,
        do: {if(removed?, do: :removed, else: :row), repo.load(row, {columns, values})}
  end

  # One stream in the key's order: the rows dated at or after `$1`, and each removed key
  # as a row of the table's type with only its key, `jsonb_populate_record` giving each
  # key's column its own type.
  defp changes(row, view, cursor, limit, leaving) do
    column = &quoted(Atom.to_string(row.__schema__(:field_source, &1)))
    keys = Enum.map(view.key, column)
    columns = Enum.map(Enum.uniq(view.key ++ leaving), column)
    table = quoted(view.name)
    of = fn alias, names -> Enum.map_join(names, ", ", &"#{alias}.#{&1}") end

    after_key = fn alias ->
      if cursor, do: " AND (#{of.(alias, keys)}) > (#{cursor_params(keys)})", else: ""
    end

    """
    SELECT false AS ehos_removed, #{of.("v", columns)} FROM #{table} v
    WHERE v.ehos_changed_at >= $1#{after_key.("v")}
    UNION ALL
    SELECT true, #{of.("p", columns)}
    FROM ehos_contract_removed_keys r
    CROSS JOIN LATERAL pg_catalog.jsonb_populate_record(NULL::#{table}, r.key) p
    WHERE r.view_table = $2 AND r.removed_at >= $1#{after_key.("p")}
      AND NOT EXISTS (SELECT 1 FROM #{table} x WHERE (#{of.("x", keys)}) = (#{of.("p", keys)}))
    ORDER BY #{Enum.join(keys, ", ")}
    LIMIT #{limit}
    """
  end

  defp quoted(name), do: ~s(") <> String.replace(name, ~s("), ~s("")) <> ~s(")

  defp cursor_params(keys), do: Enum.map_join(3..(length(keys) + 2)//1, ", ", &"$#{&1}")

  defp changes_params(repo, row, view, cursor, since) do
    after_key =
      if cursor,
        do: Enum.map(Enum.zip(view.key, cursor), fn {k, v} -> dump(repo, row, k, v) end),
        else: []

    [since, view.name | after_key]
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

  # Rows and removed keys are put in the page one at a time, until the next would pass
  # the budget. A page of rows says the read's date and the keys that left, `[]` in a
  # whole read.
  defp answer(view, model, consumer, items, more?, kind, titles, opened) do
    exported = Enum.filter(view.fields, &(&1.tree != nil))
    key_fields = key_fields(view, model)

    {kept, _bytes} =
      Enum.reduce_while(items, {[], 0}, fn {tag, log}, {kept, bytes} ->
        key = for f <- key_fields, do: Map.fetch!(log, Atom.to_string(f.name))

        out =
          case {tag, kind} do
            {:removed, :rows} -> key
            {:row, :rows} -> row(key, exported, log)
            {:row, :documents} -> document(view, key, exported, log, titles)
          end

        size = IO.iodata_length(Jason.encode_to_iodata!(out))

        if kept != [] and bytes + size > @budget,
          do: {:halt, {kept, bytes}},
          else: {:cont, {[{tag, out, key} | kept], bytes + size}}
      end)

    kept = Enum.reverse(kept)
    more? = more? or length(kept) < length(items)
    format = Document.format(view)
    last = if more?, do: kept |> List.last() |> elem(2)

    page = %{
      :format => format,
      kind => for({:row, out, _key} <- kept, do: out),
      :next => if(more?, do: next_cursor(format, consumer.version, last, opened))
    }

    if kind == :rows,
      do:
        Map.merge(page, %{
          read_at: opened.read_at,
          removed: for({:removed, key, _key} <- kept, do: key)
        }),
      else: page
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

  defp next_cursor(format, version, key, opened) do
    since = if opened.since, do: DateTime.to_iso8601(opened.since)

    [format, version, key, opened.read_at, since]
    |> Jason.encode!()
    |> Base.url_encode64(padding: false)
  end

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
