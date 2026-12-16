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
  # A page holds its subscription row while it reads; an inline rebuild waits for it
  # holding the append lock, so a page that does not finish gives way.
  @statement_timeout 15_000

  @type reason ::
          :no_actor
          | :not_found
          | :invalid_kind
          | :invalid_limit
          | :invalid_cursor
          | :format_changed
          | {:not_ready, :rebuilding | :stale | :failing | :forgetting}
          | Authorizer.reason()

  @doc false
  @spec call(term(), keyword()) :: {:ok, map()} | {:error, reason()}
  def call(input, opts) do
    with {:ok, actor} <- credential(Keyword.get(opts, :actor)),
         :ok <- holds(actor),
         {:ok, view, model, consumer} <- view(input, opts),
         :ok <- Authorizer.run(actor, request(view, model)),
         :ok <- kind(input),
         {:ok, limit} <- limit(input),
         {:ok, cursor} <- cursor(input, view, model, consumer) do
      page(view, model, consumer, limit, cursor)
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

  defp view_of(model, read_model, configured) do
    domain = Model.fetch(model.domain)
    siblings = for c <- configured, m = Model.fetch(c), m.domain == model.domain, do: m
    Fields.view(model, read_model, Fields.scope(domain, siblings))
  end

  # The documents of a view come with C8; until then a view is read as rows.
  defp kind(input) do
    case Map.get(input, "kind", "rows") do
      "rows" -> :ok
      _other -> {:error, :invalid_kind}
    end
  end

  defp limit(input) do
    case Map.get(input, "limit") do
      nil ->
        {:ok, @default_limit}

      text when is_binary(text) ->
        case Integer.parse(text) do
          {n, ""} when n in 1..@max_limit -> {:ok, n}
          _other -> {:error, :invalid_limit}
        end

      n when is_integer(n) and n in 1..@max_limit ->
        {:ok, n}

      _other ->
        {:error, :invalid_limit}
    end
  end

  # A cursor is `[format, version, key]`, the key in the log's form, as JSON in
  # base64url: opaque to the reader, which only sends it back.
  defp cursor(input, view, model, consumer) do
    case Map.get(input, "cursor") do
      nil ->
        {:ok, nil}

      text when is_binary(text) ->
        with {:ok, json} <- Base.url_decode64(text, padding: false),
             {:ok, [format, version, key]} when is_list(key) <- Jason.decode(json) do
          cond do
            format != Document.format(view) or version != consumer.version ->
              {:error, :format_changed}

            true ->
              key_values(view, model, key)
          end
        else
          _malformed -> {:error, :invalid_cursor}
        end

      _other ->
        {:error, :invalid_cursor}
    end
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

  defp page(view, model, consumer, limit, cursor) do
    repo = EhosContract.Config.fetch!(:repo)
    read_model = read_model(view, model)
    row = Module.concat(Model.module_for(model, :read_model, read_model.name), Row)

    read =
      repo.transaction(fn ->
        repo.query!("SET LOCAL statement_timeout = #{@statement_timeout}", [], log: false)

        case ready(repo, view, consumer) do
          :ok -> repo.all(rows(row, view.key, cursor, limit + 1))
          {:error, reason} -> repo.rollback(reason)
        end
      end)

    with {:ok, rows} <- read, do: {:ok, answer(view, model, read_model, consumer, rows, limit)}
  end

  defp ready(repo, view, consumer) do
    case Subscription.state(repo, consumer, lock: :key_share) do
      {:ready, record} ->
        if forgetting?(repo, view, consumer, record),
          do: {:error, {:not_ready, :forgetting}},
          else: :ok

      {state, _record} ->
        {:error, {:not_ready, state}}
    end
  end

  # An ordered read model takes an erasure after the log holds it. Until it has, a row
  # can still hold what the erasure removes; an inline one takes it in the transaction
  # that appends it.
  defp forgetting?(_repo, _view, %{delivery: :in_transaction}, _record), do: false
  defp forgetting?(_repo, _view, _consumer, nil), do: false

  defp forgetting?(repo, view, _consumer, record) do
    if Enum.any?(view.fields, &(&1.tree != nil and &1.personal)) do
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
  defp rows(row, key, cursor, limit) do
    query = from(r in row, order_by: ^Enum.map(key, &{:asc, &1}), limit: ^limit)
    if cursor == nil, do: query, else: where(query, ^after_key(Enum.zip(key, cursor)))
  end

  # `(k1, …, kn) > (v1, …, vn)`, written out: k1 > v1, or k1 = v1 and k2 > v2, and so on.
  defp after_key(pairs) do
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
  end

  defp answer(view, model, read_model, consumer, rows, limit) do
    values = Codec.values(model.domain)
    exported = Enum.filter(view.fields, &(&1.tree != nil))
    key_fields = key_fields(view, model)

    encoded =
      for r <- Enum.take(rows, limit) do
        log = Codec.encode(read_model.fields, r, values)
        key = for f <- key_fields, do: Map.fetch!(log, Atom.to_string(f.name))

        out = %{
          "key" => key,
          "values" =>
            Map.new(exported, fn f ->
              {Atom.to_string(f.name), projected(f.tree, Map.fetch!(log, Atom.to_string(f.name)))}
            end)
        }

        {out, key, IO.iodata_length(Jason.encode_to_iodata!(out))}
      end

    {kept, _bytes} =
      Enum.reduce_while(encoded, {[], 0}, fn {out, key, size}, {kept, bytes} ->
        if kept != [] and bytes + size > @budget,
          do: {:halt, {kept, bytes}},
          else: {:cont, {[{out, key} | kept], bytes + size}}
      end)

    kept = Enum.reverse(kept)
    more? = length(rows) > limit or length(kept) < length(encoded)
    format = Document.format(view)

    %{
      format: format,
      rows: Enum.map(kept, &elem(&1, 0)),
      next: if(more?, do: next_cursor(format, consumer.version, kept |> List.last() |> elem(1)))
    }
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
