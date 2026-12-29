defmodule EhosContract.EiExportTest do
  @moduledoc """
  The export's door (#808): a page of a read model's rows for EHOS's reader, through
  `EhosContract.call/3` and the query `ehos_export`. The order in which a call is
  refused, the key's order and the cursor, the cuts of a page, each state in which a
  read model is not served, and the erasure an ordered read model has not taken yet.
  `ExportRig` is the material.
  """

  use EhosContract.DataCase, async: false

  @moduletag :capture_log

  alias EhosContract.{Actor, Implementations, Subscription, SubscriptionRecord, Testing}
  alias EhosContract.EiExport.Document
  alias ExportRig.Loans
  alias ExportRig.Loans.Commands.Lend

  @clerk Actor.credential("u-clerk", ["export_rig.lend"])
  @officer Actor.credential("u-officer", [])

  @shelf "export_rig.loans:read_model:shelf_list"
  @borrowers "export_rig.loans:read_model:borrowers"

  @views ~w(export_rig_shelf_list export_rig_borrowers export_rig_branches export_rig_loan_cards)

  defp reader(views \\ @views),
    do: Actor.credential("recipient-1", ["ehos_export"], %{"ehos_export" => %{"view" => views}})

  defp lend(loan, shelf, borrower, name \\ "Anna") do
    {:ok, _} =
      EhosContract.dispatch(
        Loans,
        %Lend{loan_id: loan, shelf: shelf, borrower_id: borrower, name: name},
        actor: @clerk
      )
  end

  defp export(input, actor \\ reader()),
    do: EhosContract.call({:query, "ehos_export"}, input, actor: actor)

  defp keys(%{rows: rows}), do: Enum.map(rows, & &1["key"])

  defp scan(view, limit, cursor \\ nil, acc \\ []) do
    input = %{"view" => view, "limit" => Integer.to_string(limit)}
    input = if cursor, do: Map.put(input, "cursor", cursor), else: input
    {:ok, page} = export(input)
    acc = acc ++ keys(page)
    if page.next, do: scan(view, limit, page.next, acc), else: acc
  end

  defp set(key, changes),
    do: Repo.update_all(from(s in SubscriptionRecord, where: s.name == ^key), set: changes)

  defp register(key), do: Subscription.register!(Repo, [Implementations.consumer(key)])

  test "a page reads no field that does not leave" do
    lend("loan-1", 1, "anna")
    test = self()
    id = "page-columns-#{inspect(test)}"

    :telemetry.attach(
      id,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _event, _measurements, %{source: source, query: query}, _config ->
        if source == "export_rig_shelf_list", do: send(test, {:read, query})
      end,
      nil
    )

    try do
      assert {:ok, %{rows: [_row]}} = export(%{"view" => "export_rig_shelf_list"})
    after
      :telemetry.detach(id)
    end

    assert_received {:read, query}
    assert query =~ ~s("name")
    refute query =~ ~s("note")
  end

  describe "a call is refused, in this order" do
    test "without a credential" do
      assert export(%{"view" => "export_rig_shelf_list"}, nil) == {:error, :no_actor}
      assert export(%{"view" => "nope"}, Actor.system(:clerk)) == {:error, :no_actor}
    end

    test "without the export's capability, before the view is looked up" do
      assert export(%{"view" => "export_rig_shelf_list"}, @clerk) ==
               {:error, :missing_capability}

      assert export(%{"view" => "no_such_table"}, @clerk) == {:error, :missing_capability}
    end

    test "for a view the application does not export" do
      for view <- ["no_such_table", "dispatch_rig_balances", nil, 7] do
        assert export(%{"view" => view}) == {:error, :not_found}
      end

      assert export(%{}) == {:error, :not_found}
    end

    # As one that is not there: the refusal does not say that the application has it.
    test "for a read model that its contract does not mark" do
      model = EhosContract.Model.fetch(Loans)

      unmarked = %{
        model
        | read_models:
            Enum.map(
              model.read_models,
              &if(&1.name == :shelf_list, do: Map.delete(&1, :ei), else: &1)
            )
      }

      read = fn contract ->
        EhosContract.call({:query, "ehos_export"}, %{"view" => "export_rig_shelf_list"},
          actor: reader(),
          contracts: [contract]
        )
      end

      assert {:ok, %{rows: []}} = read.(model)
      assert read.(unmarked) == {:error, :not_found}
    end

    test "for a view the credential does not name" do
      assert export(%{"view" => "export_rig_borrowers"}, reader(["export_rig_shelf_list"])) ==
               {:error, :outside_scope}
    end

    test "for what was asked, once the view may be read" do
      view = "export_rig_shelf_list"

      for kind <- ["documents", "", "ROWS"],
          do: assert(export(%{"view" => view, "kind" => kind}) == {:error, :invalid_kind})

      for limit <- ["0", "1001", "ten", "5 ", "-1", ""],
          do: assert(export(%{"view" => view, "limit" => limit}) == {:error, :invalid_limit})

      for cursor <- ["%%%", Base.url_encode64("not json"), Base.url_encode64(~s({"a":1}))],
          do: assert(export(%{"view" => view, "cursor" => cursor}) == {:error, :invalid_cursor})
    end
  end

  describe "a page" do
    test "is in the key's order, a composite key's too, its values only what leaves" do
      lend("loan-b", 2, "anna")
      lend("loan-a", 2, "bart", "Bart")
      lend("loan-c", 1, "anna")

      assert {:ok, page} = export(%{"view" => "export_rig_shelf_list"})
      assert page.next == nil
      assert page.format == Document.format(view("export_rig_shelf_list"))
      assert keys(page) == [[1, "loan-c"], [2, "loan-a"], [2, "loan-b"]]

      assert hd(page.rows)["values"] == %{
               "shelf" => 1,
               "loan_id" => "loan-c",
               "borrower_id" => "anna",
               "name" => "Anna"
             }
    end

    test "is cut at the limit, and the cursor reads on to the end" do
      for i <- 1..7, do: lend("loan-#{i}", rem(i, 3), "b-#{i}")

      all = scan("export_rig_shelf_list", 1000)
      assert length(all) == 7
      assert all == Enum.sort(all)

      for limit <- [1, 2, 3, 6, 7], do: assert(scan("export_rig_shelf_list", limit) == all)
    end

    test "is cut at its budget, and always carries a row" do
      long = String.duplicate("a", 600_000)
      lend("loan-1", 1, "anna", long)
      lend("loan-2", 1, "bart", long)
      lend("loan-3", 1, "cleo", long)

      assert {:ok, page} = export(%{"view" => "export_rig_shelf_list"})
      assert keys(page) == [[1, "loan-1"]]
      assert page.next

      assert scan("export_rig_shelf_list", 500) == [[1, "loan-1"], [1, "loan-2"], [1, "loan-3"]]
    end

    test "a cursor of another format or version is refused, and one altered is invalid" do
      lend("loan-1", 1, "anna")
      lend("loan-2", 1, "bart")
      {:ok, %{next: next}} = export(%{"view" => "export_rig_shelf_list", "limit" => "1"})

      [format, version, key, read_at, nil] =
        next |> Base.url_decode64!(padding: false) |> Jason.decode!()

      cursor = fn parts -> parts |> Jason.encode!() |> Base.url_encode64(padding: false) end
      view = "export_rig_shelf_list"

      assert export(%{
               "view" => view,
               "cursor" => cursor.(["0" <> format, version, key, read_at, nil])
             }) == {:error, :format_changed}

      assert export(%{"view" => view, "cursor" => cursor.([format, "other", key, read_at, nil])}) ==
               {:error, :format_changed}

      for key <- [["one", "loan-1"], [1], [1, "loan-1", 3], [1, "a\u0000b"], [2 ** 64, "x"]] do
        assert export(%{
                 "view" => view,
                 "cursor" => cursor.([format, version, key, read_at, nil])
               }) ==
                 {:error, :invalid_cursor},
               inspect(key)
      end
    end

    test "a personal value whose subject was erased is null, and its row stays" do
      lend("loan-1", 1, "anna")
      {:ok, :erased} = EhosContract.erase(:borrower, "anna", actor: @officer)

      assert {:ok, %{rows: [%{"values" => %{"name" => nil, "borrower_id" => "anna"}}]}} =
               export(%{"view" => "export_rig_shelf_list"})
    end
  end

  describe "a read model that does not hold its log is not served" do
    test "an inline one with no row is served: nothing can reset it" do
      lend("loan-1", 1, "anna")
      assert {:ok, %{rows: [_]}} = export(%{"view" => "export_rig_shelf_list"})
    end

    test "an inline one being rebuilt, stale, failing, or of another version" do
      lend("loan-1", 1, "anna")
      register(@shelf)

      for {status, state} <- [rebuilding: :rebuilding, stale: :stale, failing: :failing] do
        set(@shelf, status: Atom.to_string(status))

        assert export(%{"view" => "export_rig_shelf_list"}) == {:error, {:not_ready, state}}
      end

      set(@shelf, status: "running", version: "another")
      assert export(%{"view" => "export_rig_shelf_list"}) == {:error, {:not_ready, :stale}}
    end

    test "an ordered one with no row, or until its replay reaches the head" do
      lend("loan-1", 1, "anna")
      assert export(%{"view" => "export_rig_borrowers"}) == {:error, {:not_ready, :rebuilding}}

      register(@borrowers)
      assert export(%{"view" => "export_rig_borrowers"}) == {:error, {:not_ready, :rebuilding}}

      Testing.drain(only: @borrowers)

      assert {:ok, %{rows: [%{"key" => ["loan-1"]}]}} =
               export(%{"view" => "export_rig_borrowers"})
    end

    test "an ordered one that sends personal data, until it has taken every erasure" do
      register(@borrowers)
      lend("loan-1", 1, "anna")
      Testing.drain(only: @borrowers)

      {:ok, :erased} = EhosContract.erase(:borrower, "anna", actor: @officer)

      assert export(%{"view" => "export_rig_borrowers"}) == {:error, {:not_ready, :forgetting}}

      Testing.drain(only: @borrowers)

      assert {:ok, %{rows: [%{"values" => %{"name" => nil}}]}} =
               export(%{"view" => "export_rig_borrowers"})
    end
  end

  test "every row served holds to the document's schema of its view" do
    register(@borrowers)
    lend("loan-1", 1, "anna")
    lend("loan-2", 3, "bart", "Bart")
    Testing.drain(only: @borrowers)
    {:ok, :erased} = EhosContract.erase(:borrower, "bart", actor: @officer)
    Testing.drain(only: @borrowers)

    document = Document.build(ExportRig.Domain, [Loans]) |> Document.encode() |> Jason.decode!()

    for view <- document["views"], view["exportable"] do
      schema = %{
        "type" => "object",
        "additionalProperties" => false,
        "required" => Enum.map(view["fields"], & &1["name"]),
        "properties" => Map.new(view["fields"], &{&1["name"], &1["schema"]})
      }

      root = JSV.build!(schema)
      {:ok, page} = export(%{"view" => view["name"]})
      assert page.format == view["format"]

      for row <- page.rows do
        case JSV.validate(row["values"], root) do
          {:ok, _valid} -> :ok
          {:error, error} -> flunk(inspect(JSV.normalize_error(error)))
        end
      end
    end
  end

  defp view(name) do
    domain = EhosContract.Model.fetch(ExportRig.Domain)
    model = EhosContract.Model.fetch(Loans)

    domain
    |> EhosContract.EiExport.Fields.views([model])
    |> Enum.find(&(&1.name == name))
  end
end
