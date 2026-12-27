if Code.ensure_loaded?(Plug.Conn) do
  defmodule EhosContract.Plug do
    # The names EHOS grants: v2 §16, D10 and D14. A field the host supplies: plan T1; an
    # invariant named in `invalid`: plan EL2b. No value the caller did not send: v2 §17.
    @moduledoc """
    The commands, recordings and queries of contracts over HTTP, under the names
    EHOS grants them by:

        # in the host's router, after whatever verifies the credential
        forward "/api", EhosContract.Plug, contracts: [Fulfilment.Contracts.Warehouse]

        POST /api/commands/fulfilment.assign_pick_list   {"warehouse_id": "7", "order_id": "order-1", "picker_id": "u-82"}
        POST /api/records/fulfilment.shelf_found_empty   {"warehouse_id": "7", "shelf": "B-12"}
        GET  /api/queries/fulfilment.open_pick_lists_for_warehouse?warehouse_id=7

    **It authenticates nobody.** The actor is `conn.assigns.ehos_contract_actor`,
    an `EhosContract.Actor` that the plug in front of this one built from a
    credential it verified — `ehos_contract_auth`'s, for EHOS's. Without one the
    answer is 401. A `:system` actor is the application's own code and never comes
    over HTTP, so one found there is refused too.

    **A command or a recording takes only JSON**: a `POST` without
    `content-type: application/json` answers 415, whatever its body, even an empty
    one, once the caller may make the call. A command narrowed to a scope gets 403
    `outside_scope` instead, since its scope is not read from such a body. A page of
    another origin can post a form, `text/plain` or no content type with the
    person's cookie and without asking first, but a browser asks the host before it
    sends `application/json` there. So with a cookie session in front
    (`ehos_contract_auth`'s `EhosContract.Auth.Session`, `assign_actor: true`), a
    page of another origin cannot post JSON to this plug as the person unless the
    host's CORS allows credentials for it.

    It reads the body, or the query string, and the headers, and hands them to
    `EhosContract.call/3`, which decodes them against the declaration's fields and
    goes through `EhosContract.dispatch/3`, `EhosContract.record/3` or
    `EhosContract.query/3`, so everything they check is checked here the same way;
    what is left to this module is HTTP.
    An `idempotency-key` header becomes the command's idempotency key — the
    caller's own, since a key belongs to the actor who sent it — and an
    `x-correlation-id` header its correlation.

    **Whether the caller may make the call is answered first**, by `call/3`. A
    request that fails before dispatch or query would run — a body that is not an
    object, fields that do not decode, a correlation id that is not a UUID — is asked
    of the `EhosContract.Authorizer` all the same, as the call would have been: a
    caller without the capability gets 403, not a description of the declaration's
    fields, and every request is one decision for the `Authorizer` to record.

    **One query no contract declares**, `GET <mount>/queries/ehos_export`, serves EHOS's
    reader the read models the application exports (`EhosContract.EiExport`), with its
    own answers there: 400, 409 and 503 besides those below. A caller without its
    capability gets 403 before the view is looked up, and with no decision recorded,
    since the request names no contract yet.

    | Outcome | Status | Body |
    | --- | --- | --- |
    | accepted | 200 | `command_id`, `identity` (the unit's, the one the library gave when the command created it), `positions`, `position`, `duplicate`, and each event's `type` and `position` |
    | query answered | 200 | `rows`, or `row`, in the log's form; an erased personal field is `null` |
    | rejected on an invariant | 422 | `{"rejected": "<invariant>"}` |
    | fields that do not fit | 422 | `{"invalid": {"<field>": "required" \\| "type" \\| "generated" \\| "supplied" \\| "unknown" \\| "<invariant>"}}` — `generated` for an identity sent with a command that creates its aggregate, which the library gives; `supplied` for a field the host supplies (`supplied_by: :host`), sent at all; `unknown` for a field naming an entity the command `reads:` that the host does not have (`EhosContract.Entities`); an invariant's name for a value that breaks it; `type` also for text holding a NUL (`"\\u0000"`, `%00`) |
    | a body that is not a JSON object, or cannot be read | 400 | `{"error": "body_is_not_a_json_object"}`, `{"error": "unreadable_body"}` |
    | a body past `length:`, or one that needs more memory to decode than `max_parse_heap_size:` (`init/1`) | 413 | `{"error": "body_too_large"}` |
    | a command or a recording without `content-type: application/json` | 415 | `{"error": "unsupported_media_type"}` |
    | a query string Plug cannot read: not UTF-8, a key of more than 32 parts (`a[b][c]` has 3), more than 10 000 parameters (a nested key counts at most once per level) | 400 | `{"error": "invalid_query_string"}` |
    | a query string past Plug's length | 414 | `{"error": "invalid_query_string"}` |
    | an `x-correlation-id` that is not a UUID's text | 400 | `{"error": "correlation_id_is_not_a_uuid"}` |
    | refused | 403 | `{"refused": "<reason>"}` |
    | the host could not supply a field (`EhosContract.Supplier`) | 503 | `{"error": "not_supplied"}`; nothing is written, so it may be sent again |
    | no actor | 401 | `{"error": "no_actor"}` |
    | a command that creates its aggregate, without an `idempotency-key` | 422 | `{"error": "idempotency_key_required"}` |
    | a unit's or a run's key over `EhosContract.Key.budget/0` bytes, its name and its fields escaped | 422 | `{"error": "key_too_long"}` |
    | an `idempotency-key` that is not printable ASCII of at most 255 bytes | 400 | `{"error": "idempotency_key_invalid"}` |
    | conflict, or a reused key | 409 | `{"error": "<reason>"}` |
    | personal data of an erased subject | 410 | `{"error": "subject_erased"}` |
    | a recording for a unit no command created (its identity is the library's) | 404 | `{"error": "not_created"}` |
    | no such capability | 404 | `{"error": "not_found"}` |

    No body ever carries a field value the caller did not send: a problem names
    the field, a refusal its reason.

    The limits of a query string are Plug's defaults, and hold when this plug reads
    the query first. A `Plug.Parsers` or a `Plug.Conn.fetch_query_params/2` in front of
    it reads the query with its own options, and raises `Plug.Conn.InvalidQueryError`
    for a query it cannot read: the host's error handling answers that, not this table.
    """

    @behaviour Plug

    import Plug.Conn

    alias EhosContract.{Actor, Codec, Dispatcher, Model, Receipt, Rejection}

    @typedoc "What `init/1` returns, for `call/2`."
    @opaque options :: %{contracts: [module()], length: pos_integer(), json: term()}

    @doc """
    Takes `contracts:`, the contracts whose commands, recordings and queries it serves.

    Two options limit the JSON body of a command or a recording:

      * `length:` — the most bytes the plug reads, 1 000 000 by default;
      * `max_parse_heap_size:` — the most memory, in words, that decoding one body may
        take, 4 000 000 (32 MB) by default, as `Plug.Parsers.JSON` counts it. Decoding
        needs about 30 times the size of a body like `{"n": [0, 0, 0, …]}`, and about
        85 times the size of one like `{"n": [{}, {}, {}, …]}`.

    A body past either answers 413 `body_too_large`, and closes an HTTP/1 connection.
    A client that sends more than `length:` may see the connection close before it
    reads the 413, as with `Plug.Parsers`. Raise `length:` and, for a dense
    body, `max_parse_heap_size:` together:

        forward "/api", EhosContract.Plug,
          contracts: [Fulfilment.Contracts.Warehouse],
          length: 4_000_000,
          max_parse_heap_size: 16_000_000

    Both take a positive integer, and nothing else: there is no way to turn a limit
    off. `init/1` raises `ArgumentError` for another value, and for an option it does
    not take, so a router with one does not compile.

    A body that a `Plug.Parsers` in front of this plug has read already is taken as it
    is, under that plug's limits.
    """
    @impl true
    @spec init(keyword()) :: options()
    def init(opts) do
      opts =
        Keyword.validate!(opts, [:contracts, length: 1_000_000, max_parse_heap_size: 4_000_000])

      contracts = Keyword.fetch!(opts, :contracts)
      length = positive!(opts, :length)

      json =
        Plug.Parsers.JSON.init(
          json_decoder: Jason,
          nest_all_json: true,
          max_parse_heap_size: positive!(opts, :max_parse_heap_size),
          body_reader: {__MODULE__, :read_given_body, []}
        )

      %{contracts: List.wrap(contracts), length: length, json: json}
    end

    defp positive!(opts, key) do
      case Keyword.fetch!(opts, key) do
        value when is_integer(value) and value > 0 ->
          value

        other ->
          raise ArgumentError,
                "#{inspect(__MODULE__)} takes a positive integer as #{key}:, not #{inspect(other)}"
      end
    end

    @doc "Serves one request, or answers 404 for a path it does not route."
    @impl true
    @spec call(Plug.Conn.t(), options()) :: Plug.Conn.t()
    def call(conn, %{contracts: _contracts, length: _length, json: _json} = opts) do
      case {conn.method, conn.path_info} do
        {"POST", ["commands", capability]} -> serve(conn, opts, :command, capability)
        {"POST", ["records", capability]} -> serve(conn, opts, :record, capability)
        {"GET", ["queries", "ehos_export"]} -> export(conn, opts)
        {"GET", ["queries", capability]} -> serve(conn, opts, :query, capability)
        _ -> reply(conn, 404, %{error: "not_found"})
      end
    end

    defp serve(conn, %{contracts: contracts} = limits, kind, capability) do
      case {Dispatcher.route(contracts, kind, capability), conn.assigns[:ehos_contract_actor]} do
        # Before the body is read: a caller without a credential costs no parsing.
        {{:ok, _model, _declaration}, actor}
        when not is_struct(actor, Actor) or actor.kind != :credential ->
          reply(conn, 401, %{error: "no_actor"})

        {{:ok, model, declaration}, _actor} ->
          values = Codec.values(model.domain)
          fields = if kind == :query, do: declaration.params, else: declaration.fields
          {conn, input, unread} = input(conn, kind, fields, values, limits)

          opts =
            [actor: conn.assigns[:ehos_contract_actor], contracts: [model.module]]
            |> headers(conn, kind)

          answer(
            conn,
            kind,
            model,
            declaration,
            values,
            unread,
            call(kind, capability, input, opts)
          )

        {{:error, :not_found}, _actor} ->
          reply(conn, 404, %{error: "not_found"})
      end
    end

    # #808: the export's door (`EhosContract.EiExport`), read by EHOS's reader alone.
    defp export(conn, %{contracts: contracts}) do
      case conn.assigns[:ehos_contract_actor] do
        %Actor{kind: :credential} = actor -> export(query_params(conn), contracts, actor)
        _none -> reply(conn, 401, %{error: "no_actor"})
      end
    end

    defp export({:ok, conn, params}, contracts, actor),
      do: exported(conn, call(:query, "ehos_export", params, actor: actor, contracts: contracts))

    # Whether the caller may ask is answered first, as for every query.
    defp export({:error, conn, status}, _contracts, actor) do
      if MapSet.member?(actor.capabilities, EhosContract.EiExport.capability()),
        do: reply(conn, status, %{error: "invalid_query_string"}),
        else: reply(conn, 403, %{refused: :missing_capability})
    end

    defp query_params(conn) do
      conn = fetch_query_params(conn)
      {:ok, conn, conn.query_params}
    rescue
      error in Plug.Conn.InvalidQueryError -> {:error, conn, error.plug_status || 400}
    end

    defp exported(conn, {:ok, page}), do: reply(conn, 200, page)
    defp exported(conn, {:error, :no_actor}), do: reply(conn, 401, %{error: "no_actor"})
    defp exported(conn, {:error, :not_found}), do: reply(conn, 404, %{error: "not_found"})

    defp exported(conn, {:error, reason})
         when reason in [:invalid_kind, :invalid_limit, :invalid_cursor, :invalid_since],
         do: reply(conn, 400, %{error: reason})

    defp exported(conn, {:error, reason}) when reason in [:format_changed, :unknown_since],
      do: reply(conn, 409, %{error: reason})

    defp exported(conn, {:error, {:not_ready, state}}),
      do: reply(conn, 503, %{error: "not_ready", state: state})

    defp exported(conn, {:error, reason}), do: reply(conn, 403, %{refused: reason})

    # Whether the caller may is answered inside, before what is wrong with what it sent.
    defp call(kind, capability, input, opts),
      do: EhosContract.call({kind, capability}, input, opts)

    defp headers(opts, _conn, :query), do: opts

    defp headers(opts, conn, _command_or_record) do
      opts
      |> put_header(conn, :idempotency_key, "idempotency-key")
      |> put_header(conn, :correlation_id, "x-correlation-id")
    end

    defp answer(conn, :query, model, declaration, values, _unread, {:ok, answer}) do
      read_model = Enum.find(model.read_models, &(&1.name == declaration.reads))
      encode = &Codec.encode(read_model.fields, &1, values)

      if declaration.returns == :one,
        do: reply(conn, 200, %{row: answer && encode.(answer)}),
        else: reply(conn, 200, %{rows: Enum.map(answer, encode)})
    end

    defp answer(conn, _kind, _model, _declaration, _values, _unread, {:error, :no_actor}),
      do: reply(conn, 401, %{error: "no_actor"})

    # What the body was, which only this door knows: unreadable, or not a JSON object.
    defp answer(conn, _kind, _model, _declaration, _values, unread, {:error, :not_an_object}) do
      case unread do
        {status, error} -> reply(conn, status, %{error: error})
        error -> reply(conn, 400, %{error: error || "body_is_not_a_json_object"})
      end
    end

    defp answer(
           conn,
           _kind,
           _model,
           _declaration,
           _values,
           _unread,
           {:error, :correlation_id_is_not_a_uuid}
         ),
         do: reply(conn, 400, %{error: "correlation_id_is_not_a_uuid"})

    defp answer(conn, _kind, model, _declaration, _values, _unread, result),
      do: reply_to(conn, model, result)

    defp reply_to(conn, model, result) do
      case result do
        {:ok, %Receipt{} = receipt} ->
          reply(conn, 200, %{
            command_id: receipt.command_id,
            identity: receipt.identity,
            positions: receipt.positions,
            position: receipt.position,
            duplicate: receipt.duplicate,
            events:
              for(
                event <- receipt.events,
                do: %{type: type(model, event), position: event.__meta__.position}
              )
          })

        {:error, %Rejection{invariant: invariant}} ->
          reply(conn, 422, %{rejected: invariant})

        {:error, reason} ->
          refused(conn, reason)
      end
    end

    # A broken invariant is named where `required` or `type` would be: D9 keeps those
    # words from being an invariant's name.
    defp refused(conn, {:invalid, problems}) do
      invalid =
        Map.new(problems, fn
          {field, {:invariant, invariant}} -> {field, invariant}
          problem -> problem
        end)

      reply(conn, 422, %{invalid: invalid})
    end

    defp refused(conn, reason) when reason in [:idempotency_key_required, :key_too_long],
      do: reply(conn, 422, %{error: reason})

    defp refused(conn, :idempotency_key_invalid),
      do: reply(conn, 400, %{error: :idempotency_key_invalid})

    defp refused(conn, reason) when reason in [:conflict, :idempotency_key_reused],
      do: reply(conn, 409, %{error: reason})

    defp refused(conn, :subject_erased), do: reply(conn, 410, %{error: :subject_erased})

    # Plan T1: the host could not give a field it supplies. The reason is the host's,
    # and stays out of the answer; nothing was written, so the request may be sent again.
    defp refused(conn, {:not_supplied, _reason}),
      do: reply(conn, 503, %{error: :not_supplied})

    # A recording for a unit whose identity the library gives, and that no command
    # created: there is no such unit, which is not a refusal of the caller.
    defp refused(conn, :not_created), do: reply(conn, 404, %{error: :not_created})

    defp refused(conn, reason), do: reply(conn, 403, %{refused: reason})

    # The input as this door read it, and, when it could not read an object, what the
    # body was instead, for the answer once the caller may know it.
    # A query string Plug cannot read — not UTF-8, nested too deep, more than 10 000
    # parameters, or too long (414) — is refused as it is read: no input, and the
    # answer once the caller may know it.
    defp input(conn, :query, fields, values, _json) do
      {conn, input} = decode_query_params(conn, fields, values)
      {conn, input, nil}
    rescue
      error in Plug.Conn.InvalidQueryError ->
        {conn, nil, {error.plug_status || 400, "invalid_query_string"}}
    end

    # Only a JSON body: a browser sends a form, text/plain or no type to another origin
    # without a preflight, so with a cookie session in front a page there could post as
    # the person. Checked whether the body is read here or was parsed by a plug in front.
    defp input(conn, kind, _fields, _values, limits) when kind in [:command, :record] do
      if json?(conn),
        do: read_input(conn, limits),
        else: {conn, nil, {415, "unsupported_media_type"}}
    end

    defp json?(conn) do
      case get_req_header(conn, "content-type") do
        [content_type] ->
          match?({:ok, "application", "json", _params}, Plug.Conn.Utils.media_type(content_type))

        _none_or_many ->
          false
      end
    end

    # Read here, and the conn that read is the one answered on: an adapter that keeps the
    # connection open reads what it believes is left of the body before the next request.
    # A body past the limit, or one the adapter could not read, closes an HTTP/1
    # connection instead of leaving the adapter to drain it.
    defp read_input(%{body_params: %Plug.Conn.Unfetched{}} = conn, %{length: length} = limits) do
      case read_body(conn, length: length) do
        {:ok, read, conn} -> decode_input(put_private(conn, :ehos_contract_body, read), limits)
        {:more, _partial, conn} -> {close(conn), nil, {413, "body_too_large"}}
        {:error, _reason} -> {close(conn), nil, {400, "unreadable_body"}}
      end
    end

    defp read_input(conn, _limits), do: {conn, conn.body_params, nil}

    # Through Plug's JSON parser, for its limit on the memory that decoding takes; it gets
    # the body already read (`read_given_body/2`), which is not kept on the conn after. `nest_all_json` puts every document
    # under "_json", so an object whose own key is "_json" is not taken for something else.
    defp decode_input(conn, limits) do
      {conn, input, unread} = parse_input(conn, limits)
      {%{conn | private: Map.delete(conn.private, :ehos_contract_body)}, input, unread}
    end

    defp parse_input(conn, %{json: json}) do
      case Plug.Parsers.JSON.parse(conn, "application", "json", %{}, json) do
        {:ok, %{"_json" => %{} = object}, conn} -> {conn, object, nil}
        {:ok, %{"_json" => _not_an_object}, conn} -> {conn, nil, "body_is_not_a_json_object"}
        {:ok, %{} = _empty, conn} -> {conn, %{}, nil}
      end
    rescue
      Plug.Parsers.RequestTooLargeError -> {close(conn), nil, {413, "body_too_large"}}
      Plug.Parsers.ParseError -> {conn, nil, "body_is_not_a_json_object"}
    end

    @doc false
    @spec read_given_body(Plug.Conn.t(), keyword()) :: {:ok, binary(), Plug.Conn.t()}
    def read_given_body(conn, _opts), do: {:ok, conn.private.ehos_contract_body, conn}

    # HTTP/2 has no such header, and a stream needs none.
    defp close(conn) do
      if get_http_protocol(conn) in [:"HTTP/1", :"HTTP/1.0", :"HTTP/1.1"],
        do: put_resp_header(conn, "connection", "close"),
        else: conn
    end

    @doc false
    @spec decode_query_params(Plug.Conn.t(), [map()], map()) :: {Plug.Conn.t(), map()}
    def decode_query_params(conn, fields, values) do
      conn = fetch_query_params(conn)
      lists = for field <- fields, list_type?(field.type, values), do: Atom.to_string(field.name)
      {conn, Map.merge(conn.query_params, repeated_values(conn.query_string, lists))}
    end

    # Plug keeps the last of a repeated key, so a list's values are read from the query
    # again, only when a field is a list. As Plug reads it: one piece at a time, an empty
    # piece skipped before it is decoded (Plug does not count one toward its limit of
    # parameters), and only the values of those fields kept.
    defp repeated_values(_query, []), do: %{}

    defp repeated_values(query, lists) do
      query
      |> repeated_values(:binary.compile_pattern("&"), lists, %{})
      |> Map.new(fn {name, values} -> {name, Enum.reverse(values)} end)
    end

    defp repeated_values(query, ampersand, lists, repeated) do
      case :binary.split(query, ampersand) do
        [piece, rest] -> repeated_values(rest, ampersand, lists, take(piece, lists, repeated))
        [piece] -> take(piece, lists, repeated)
      end
    end

    defp take("", _lists, repeated), do: repeated

    defp take(piece, lists, repeated) do
      {name, value} =
        case :binary.split(piece, "=") do
          [name, value] -> {URI.decode_www_form(name), URI.decode_www_form(value)}
          [name] -> {URI.decode_www_form(name), ""}
        end

      if name in lists, do: Map.update(repeated, name, [value], &[value | &1]), else: repeated
    end

    defp list_type?({:list, _inner}, _values), do: true

    defp list_type?(type, values) when is_atom(type) and is_map_key(values, type) do
      case Map.fetch!(values, type) do
        %{type: nil} -> false
        %{type: inner} -> list_type?(inner, values)
      end
    end

    defp list_type?(_type, _values), do: false

    defp put_header(opts, conn, key, header) do
      case get_req_header(conn, header) do
        [value | _] -> Keyword.put(opts, key, value)
        [] -> opts
      end
    end

    defp type(model, %module{}) do
      Enum.find_value(model.events, fn event ->
        Model.module_for(model, :event, event.name) == module && event.type
      end)
    end

    defp reply(conn, status, body) do
      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, Jason.encode!(body))
      |> halt()
    end
  end
end
