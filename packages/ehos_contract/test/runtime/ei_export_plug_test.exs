defmodule EhosContract.EiExportPlugTest do
  @moduledoc """
  The export's door over HTTP (#808): `GET <mount>/queries/ehos_export`, each answer's
  status and body, as `EhosContract.Plug` gives them.
  """

  use EhosContract.DataCase, async: false

  @moduletag :capture_log

  import Plug.Conn
  import Plug.Test

  alias EhosContract.Actor
  alias ExportRig.Loans.Commands.Lend

  @opts EhosContract.Plug.init(contracts: [ExportRig.Loans])
  @clerk Actor.credential("u-clerk", ["export_rig.lend"])

  defp reader(views \\ ["export_rig_shelf_list"]),
    do: Actor.credential("recipient-1", ["ehos_export"], %{"ehos_export" => %{"view" => views}})

  defp get(path, actor) do
    conn(:get, path)
    |> assign(:ehos_contract_actor, actor)
    |> EhosContract.Plug.call(@opts)
  end

  defp json(conn), do: Jason.decode!(conn.resp_body)

  setup do
    for loan <- ["loan-1", "loan-2"],
        do: {:ok, _} = EhosContract.dispatch(ExportRig.Loans, lend(loan), actor: @clerk)

    :ok
  end

  defp lend(loan), do: %Lend{loan_id: loan, shelf: 1, borrower_id: "anna", name: "Anna"}

  test "a page of rows, and the cursor of the next" do
    conn = get("/queries/ehos_export?view=export_rig_shelf_list&limit=1", reader())
    assert conn.status == 200

    assert %{
             "format" => format,
             "rows" => [%{"key" => [1, "loan-1"], "values" => %{"name" => "Anna"}}],
             "removed" => [],
             "read_at" => read_at,
             "next" => next
           } = json(conn)

    assert format =~ ~r/^[0-9a-f]{12}$/

    conn = get("/queries/ehos_export?view=export_rig_shelf_list&cursor=#{next}", reader())

    assert %{"rows" => [%{"key" => [1, "loan-2"]}], "read_at" => ^read_at, "next" => nil} =
             json(conn)

    # The date, sent back as it came: it ends in `Z`, so it needs no escape.
    {:ok, _} = EhosContract.dispatch(ExportRig.Loans, lend("loan-3"), actor: @clerk)
    conn = get("/queries/ehos_export?view=export_rig_shelf_list&since=#{read_at}", reader())

    assert %{"rows" => [%{"key" => [1, "loan-3"]}], "removed" => [], "next" => nil} =
             json(conn)
  end

  test "a page of documents, under documents" do
    conn =
      get(
        "/queries/ehos_export?view=export_rig_loan_cards&kind=documents",
        reader(["export_rig_loan_cards"])
      )

    assert conn.status == 200

    assert %{"documents" => [%{"key" => ["loan-1"], "title" => "loan-1"}, _], "next" => nil} =
             json(conn)

    refute Map.has_key?(json(conn), "rows")
  end

  test "each refusal, with its status and body" do
    other = ["export_rig_shelf_list", "export_rig_borrowers"]

    cursor =
      ["000000000000", "v", [1, "a"], nil, nil]
      |> Jason.encode!()
      |> Base.url_encode64(padding: false)

    for {query, actor, status, body} <- [
          {"view=export_rig_shelf_list", nil, 401, %{"error" => "no_actor"}},
          {"view=export_rig_shelf_list", Actor.system(:clerk), 401, %{"error" => "no_actor"}},
          {"view=export_rig_shelf_list", @clerk, 403, %{"refused" => "missing_capability"}},
          {"view=nope", reader(), 404, %{"error" => "not_found"}},
          {"view[a]=b", reader(), 404, %{"error" => "not_found"}},
          {"view=export_rig_borrowers", reader(), 403, %{"refused" => "outside_scope"}},
          {"view=export_rig_shelf_list&limit=0", reader(), 400, %{"error" => "invalid_limit"}},
          {"view=export_rig_shelf_list&kind=x", reader(), 400, %{"error" => "invalid_kind"}},
          {"view=export_rig_shelf_list&cursor=%25", reader(), 400,
           %{"error" => "invalid_cursor"}},
          {"view=export_rig_shelf_list&cursor=#{cursor}", reader(), 409,
           %{"error" => "format_changed"}},
          {"view=export_rig_shelf_list&since=yesterday", reader(), 400,
           %{"error" => "invalid_since"}},
          {"view=export_rig_shelf_list&since=2000-01-01T00:00:00Z", reader(), 409,
           %{"error" => "unknown_since"}},
          {"view=export_rig_borrowers", reader(other), 503,
           %{"error" => "not_ready", "state" => "rebuilding"}},
          {"view=%FF", reader(), 400, %{"error" => "invalid_query_string"}},
          {"view=%FF", @clerk, 403, %{"refused" => "missing_capability"}}
        ] do
      conn = get("/queries/ehos_export?" <> query, actor)
      assert {conn.status, json(conn)} == {status, body}, query <> ": " <> conn.resp_body
    end
  end

  # The door reads its query through Plug's defaults, as the door of a declared query does,
  # so Plug's three limits hold here too: a query past one gets the same answer at both, after
  # the same check of the caller, and a query within them is read.
  test "a query string too deep, with too many parameters or too long is answered as at a query" do
    reader =
      Actor.credential("recipient-1", ["ehos_export", "dispatch_rig.balance_of"], %{
        "ehos_export" => %{"view" => ["export_rig_shelf_list"]}
      })

    stranger = Actor.credential("u-2", [])
    ledger = EhosContract.Plug.init(contracts: [DispatchRig.Ledger])

    answer = fn path, opts, actor ->
      conn =
        conn(:get, path) |> assign(:ehos_contract_actor, actor) |> EhosContract.Plug.call(opts)

      {conn.status, json(conn)}
    end

    nested = &("view" <> String.duplicate("[a]", &1) <> "=1")

    params =
      &("view=export_rig_shelf_list&" <> Enum.map_join(1..&1//1, "&", fn n -> "p#{n}=1" end))

    # A query string of exactly this many bytes.
    long = &("view=export_rig_shelf_list&x=" <> String.duplicate("a", &1 - 29))
    unreadable = {400, %{"error" => "invalid_query_string"}}
    refused = {403, %{"refused" => "missing_capability"}}

    for {query, past} <- [
          {nested.(32), unreadable},
          {params.(10_000), unreadable},
          {long.(1_000_001), {414, %{"error" => "invalid_query_string"}}}
        ],
        {actor, expected} <- [{reader, past}, {stranger, refused}] do
      assert answer.("/queries/ehos_export?" <> query, @opts, actor) == expected
      assert answer.("/queries/dispatch_rig.balance_of?" <> query, ledger, actor) == expected
    end

    assert answer.("/queries/ehos_export?" <> nested.(31), @opts, reader) ==
             {404, %{"error" => "not_found"}}

    for query <- [params.(9_999), long.(1_000_000)] do
      assert {200, %{"rows" => [_, _]}} = answer.("/queries/ehos_export?" <> query, @opts, reader)
    end
  end
end
