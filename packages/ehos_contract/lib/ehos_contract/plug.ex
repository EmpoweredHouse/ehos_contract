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
    | a command or a recording without `content-type: application/json` | 415 | `{"error": "unsupported_media_type"}` |
    | a query string Plug cannot read: not UTF-8, nested too deep | 400 | `{"error": "invalid_query_string"}` |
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
    """

    @behaviour Plug

    import Plug.Conn

    alias EhosContract.{Actor, Codec, Dispatcher, Model, Receipt, Rejection}

    @doc "Takes `contracts:`, the contracts whose commands, recordings and queries it serves."
    @impl true
    @spec init(keyword()) :: %{contracts: [module()]}
    def init(opts) do
      contracts = Keyword.fetch!(opts, :contracts)
      %{contracts: List.wrap(contracts)}
    end

    @doc "Serves one request, or answers 404 for a path it does not route."
    @impl true
    @spec call(Plug.Conn.t(), %{contracts: [module()]}) :: Plug.Conn.t()
    def call(conn, %{contracts: contracts}) do
      case {conn.method, conn.path_info} do
        {"POST", ["commands", capability]} -> serve(conn, contracts, :command, capability)
        {"POST", ["records", capability]} -> serve(conn, contracts, :record, capability)
        {"GET", ["queries", "ehos_export"]} -> export(conn, contracts)
        {"GET", ["queries", capability]} -> serve(conn, contracts, :query, capability)
        _ -> reply(conn, 404, %{error: "not_found"})
      end
    end

    defp serve(conn, contracts, kind, capability) do
      case {Dispatcher.route(contracts, kind, capability), conn.assigns[:ehos_contract_actor]} do
        # Before the body is read: a caller without a credential costs no parsing.
        {{:ok, _model, _declaration}, actor}
        when not is_struct(actor, Actor) or actor.kind != :credential ->
          reply(conn, 401, %{error: "no_actor"})

        {{:ok, model, declaration}, _actor} ->
          values = Codec.values(model.domain)
          fields = if kind == :query, do: declaration.params, else: declaration.fields
          {conn, input, unread} = input(conn, kind, fields, values)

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
    defp export(conn, contracts) do
      case conn.assigns[:ehos_contract_actor] do
        %Actor{kind: :credential} = actor ->
          case query_params(conn) do
            {:ok, conn, params} ->
              exported(
                conn,
                call(:query, "ehos_export", params, actor: actor, contracts: contracts)
              )

            # Whether the caller may ask is answered first, as for every query.
            {:error, conn, status} ->
              if MapSet.member?(actor.capabilities, EhosContract.EiExport.capability()),
                do: reply(conn, status, %{error: "invalid_query_string"}),
                else: reply(conn, 403, %{refused: :missing_capability})
          end

        _none ->
          reply(conn, 401, %{error: "no_actor"})
      end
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
         when reason in [:invalid_kind, :invalid_limit, :invalid_cursor],
         do: reply(conn, 400, %{error: reason})

    defp exported(conn, {:error, :format_changed}),
      do: reply(conn, 409, %{error: "format_changed"})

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
    # A query string Plug cannot read — not UTF-8, nested too deep, or too long (414) — is
    # refused as it is read: no input, and the answer once the caller may know it.
    defp input(conn, :query, fields, values) do
      {conn, input} = decode_query_params(conn, fields, values)
      {conn, input, nil}
    rescue
      error in Plug.Conn.InvalidQueryError ->
        {conn, nil, {error.plug_status || 400, "invalid_query_string"}}
    end

    # Only a JSON body: a browser sends a form, text/plain or no type to another origin
    # without a preflight, so with a cookie session in front a page there could post as
    # the person. Checked whether the body is read here or was parsed by a plug in front.
    defp input(conn, kind, _fields, _values) when kind in [:command, :record] do
      if json?(conn),
        do: read_input(conn),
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

    defp read_input(%{body_params: %Plug.Conn.Unfetched{}} = conn) do
      case read_body(conn) do
        {:ok, "", conn} ->
          {conn, %{}, nil}

        {:ok, body, conn} ->
          case Jason.decode(body) do
            {:ok, %{} = decoded} -> {conn, decoded, nil}
            _not_an_object -> {conn, nil, "body_is_not_a_json_object"}
          end

        _unreadable ->
          {conn, nil, "unreadable_body"}
      end
    end

    defp read_input(conn), do: {conn, conn.body_params, nil}

    @doc false
    @spec decode_query_params(Plug.Conn.t(), [map()], map()) :: {Plug.Conn.t(), map()}
    def decode_query_params(conn, fields, values) do
      conn = fetch_query_params(conn)
      pairs = Enum.to_list(URI.query_decoder(conn.query_string))

      input =
        Enum.reduce(fields, conn.query_params, fn field, params ->
          if list_type?(field.type, values) do
            name = Atom.to_string(field.name)
            repeated = for {^name, value} <- pairs, do: value
            if repeated == [], do: params, else: Map.put(params, name, repeated)
          else
            params
          end
        end)

      {conn, input}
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
