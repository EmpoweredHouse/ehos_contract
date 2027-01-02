defmodule EhosContract.EiExportChangesTest do
  @moduledoc """
  A read of the export by changes: `since` on the first page, the date an earlier read
  gave as `read_at`, and a page of the rows that changed since then and the keys of the
  rows that left, in the key's order. The two refusals, `invalid_since` and
  `unknown_since`, the record that starts again, and the purge of old removed keys.
  `ExportRig`'s shelf list is the material; its table keeps the record from its
  migration. The writers that overlap a read, on real commits, are in
  `EhosContract.EiExportChangesCommitsTest`.
  """

  use EhosContract.DataCase, async: false

  @moduletag :capture_log

  alias EhosContract.Actor
  alias ExportRig.Loans
  alias ExportRig.Loans.Commands.Lend

  @clerk Actor.credential("u-clerk", ["export_rig.lend"])
  @view "export_rig_shelf_list"
  @cards "export_rig_loan_cards"
  @reader Actor.credential("recipient-1", ["ehos_export"], %{
            "ehos_export" => %{"view" => [@view, "export_rig_borrowers", @cards]}
          })

  defp lend(loan, shelf, borrower \\ "anna") do
    {:ok, _} =
      EhosContract.dispatch(
        Loans,
        %Lend{loan_id: loan, shelf: shelf, borrower_id: borrower, name: "Anna"},
        actor: @clerk
      )
  end

  defp export(input), do: EhosContract.call({:query, "ehos_export"}, input, actor: @reader)

  # Every page of one read, the first with `since` when one is given.
  defp read(since, limit \\ 500) do
    first = %{"view" => @view, "limit" => Integer.to_string(limit)}
    first = if since, do: Map.put(first, "since", since), else: first
    pages(first, [])
  end

  defp pages(input, acc) do
    {:ok, page} = export(input)
    acc = [page | acc]

    if page.next,
      do: pages(%{"view" => @view, "limit" => input["limit"], "cursor" => page.next}, acc),
      else: Enum.reverse(acc)
  end

  # What a read holds, in the order it gives it: `{:row, key}` and `{:removed, key}`.
  defp items(pages) do
    for page <- pages,
        item <-
          Enum.sort_by(
            Enum.map(page.rows, &{:row, &1["key"]}) ++ Enum.map(page.removed, &{:removed, &1}),
            &elem(&1, 1)
          ),
        do: item
  end

  defp read_at(pages), do: hd(pages).read_at

  defp record, do: Repo.query!(record_sql(), [@view]).rows |> List.first()

  defp record_sql,
    do: "SELECT begins_at, last_read_at FROM ehos_contract_view_records WHERE view_table = $1"

  defp shift(text, seconds) do
    {:ok, at, 0} = DateTime.from_iso8601(text)
    at |> DateTime.add(seconds, :second) |> DateTime.to_iso8601()
  end

  describe "a read by changes" do
    test "gives the rows changed and the keys that left since the date, in the key's order" do
      lend("loan-1", 1)
      lend("loan-2", 1)
      lend("loan-3", 2)
      since = read_at(read(nil))

      Repo.query!("UPDATE #{@view} SET name = 'Bea' WHERE loan_id = 'loan-2'")
      Repo.query!("DELETE FROM #{@view} WHERE loan_id = 'loan-1'")
      lend("loan-4", 1)

      pages = read(since)

      assert items(pages) == [
               {:removed, [1, "loan-1"]},
               {:row, [1, "loan-2"]},
               {:row, [1, "loan-4"]}
             ]

      assert [%{"values" => %{"name" => "Bea"}}, _loan_4] = hd(pages).rows
    end

    test "counts rows and removed keys together in its limit, and each page has the first's date" do
      for i <- 1..4, do: lend("loan-#{i}", 1)
      since = read_at(read(nil))
      Repo.query!("DELETE FROM #{@view} WHERE loan_id IN ('loan-1', 'loan-3')")
      Repo.query!("UPDATE #{@view} SET name = 'Bea' WHERE loan_id IN ('loan-2', 'loan-4')")

      pages = read(since, 1)

      assert length(pages) == 4
      assert Enum.all?(pages, &(length(&1.rows) + length(&1.removed) == 1))
      assert pages |> Enum.map(& &1.read_at) |> Enum.uniq() == [read_at(pages)]

      assert items(pages) == [
               {:removed, [1, "loan-1"]},
               {:row, [1, "loan-2"]},
               {:removed, [1, "loan-3"]},
               {:row, [1, "loan-4"]}
             ]
    end

    test "gives a key that came back as its row, not as a removed key" do
      lend("loan-1", 1)
      since = read_at(read(nil))
      Repo.query!("DELETE FROM #{@view} WHERE loan_id = 'loan-1'")

      Repo.query!(
        "INSERT INTO #{@view} (shelf, loan_id, borrower_id, name) VALUES (1, 'loan-1', 'anna', 'Ann')"
      )

      assert items(read(since)) == [{:row, [1, "loan-1"]}]
    end

    test "gives nothing when nothing changed, and a date to read on from" do
      lend("loan-1", 1)
      since = read_at(read(nil))

      assert [%{rows: [], removed: [], next: nil, read_at: read_at}] = read(since)
      assert read_at > since
    end
  end

  describe "a whole read" do
    test "gives a date too, in UTC with microseconds, and no removed keys" do
      lend("loan-1", 1)
      Repo.query!("DELETE FROM #{@view} WHERE loan_id = 'loan-1'")
      lend("loan-2", 1)

      [page] = read(nil)

      assert page.removed == []
      assert page.read_at =~ ~r/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z\z/
      assert [_begins_at, %DateTime{} = last] = record()
      assert DateTime.to_iso8601(last) == page.read_at
    end

    test "of a table that keeps no record gives no date, and a read by changes is refused" do
      lend("loan-1", 1)
      since = read_at(read(nil))
      Repo.query!("DELETE FROM ehos_contract_view_records WHERE view_table = $1", [@view])

      assert [%{read_at: nil, rows: [_row]}] = read(nil)
      assert export(%{"view" => @view, "since" => since}) == {:error, :unknown_since}
    end

    test "inside a caller's transaction gives no date, and a read by changes is refused" do
      lend("loan-1", 1)
      since = read_at(read(nil))

      Repo.transaction(fn ->
        assert {:ok, %{read_at: nil}} = export(%{"view" => @view})
        assert export(%{"view" => @view, "since" => since}) == {:error, :unknown_since}
      end)
    end
  end

  describe "since is refused" do
    test "as invalid when the door cannot read it, beside a cursor, or with documents" do
      for i <- 1..2, do: lend("loan-#{i}", 1)
      [%{read_at: since, next: next}, _second] = read(nil, 1)

      for bad <- ["yesterday", "2026-12-22", "", "2026-12-22T10:00:00", 7] do
        assert export(%{"view" => @view, "since" => bad}) == {:error, :invalid_since},
               inspect(bad)
      end

      assert export(%{"view" => @view, "since" => since, "cursor" => next}) ==
               {:error, :invalid_since}

      assert export(%{"view" => "export_rig_borrowers", "kind" => "documents", "since" => since}) ==
               {:error, :invalid_since}
    end

    test "as unknown before the record begins, which then stays as it was" do
      lend("loan-1", 1)
      read(nil)
      before = record()

      assert export(%{"view" => @view, "since" => "2000-01-01T00:00:00.000000Z"}) ==
               {:error, :unknown_since}

      assert record() == before
    end

    test "as unknown when later than any date given out, and the record starts again" do
      lend("loan-1", 1)
      given = read_at(read(nil))

      assert export(%{"view" => @view, "since" => shift(given, 3600)}) ==
               {:error, :unknown_since}

      assert export(%{"view" => @view, "since" => given}) == {:error, :unknown_since}
    end

    test "as unknown when no date was given out yet, and the record starts again" do
      lend("loan-1", 1)
      given = read_at(read(nil))
      Repo.query!("UPDATE ehos_contract_view_records SET last_read_at = NULL")
      [begins_at, nil] = record()

      assert export(%{"view" => @view, "since" => given}) == {:error, :unknown_since}
      assert [later, nil] = record()
      assert DateTime.compare(later, begins_at) == :gt
    end

    test "as unknown on a later page, when the record started again after the first" do
      for i <- 1..2, do: lend("loan-#{i}", 1)
      since = read_at(read(nil))
      Repo.query!("UPDATE #{@view} SET name = 'Bea'")

      {:ok, %{next: next}} = export(%{"view" => @view, "since" => since, "limit" => "1"})
      Repo.query!("TRUNCATE #{@view}")

      assert export(%{"view" => @view, "cursor" => next}) == {:error, :unknown_since}
    end
  end

  describe "a cursor of a read by changes, sent for documents, is invalid" do
    # The next page of a read by changes of the loan cards, whose first page held one
    # item, after `changes` ran on the cards.
    defp changes_cursor(changes) do
      for i <- 1..3, do: lend("loan-#{i}", 1)
      {:ok, %{read_at: since}} = export(%{"view" => @cards})
      changes.()

      {:ok, %{next: next}} = export(%{"view" => @cards, "since" => since, "limit" => "1"})
      %{"view" => @cards, "kind" => "documents", "cursor" => next}
    end

    test "with a removed key on the page it would serve" do
      input =
        changes_cursor(fn ->
          Repo.query!("DELETE FROM #{@cards} WHERE loan_id IN ('loan-1', 'loan-2')")
          Repo.query!("UPDATE #{@cards} SET status = 'returned' WHERE loan_id = 'loan-3'")
        end)

      assert export(input) == {:error, :invalid_cursor}
    end

    test "with only changed rows on the page it would serve" do
      input =
        changes_cursor(fn ->
          Repo.query!("UPDATE #{@cards} SET status = 'returned' WHERE loan_id <> 'loan-1'")
        end)

      assert export(input) == {:error, :invalid_cursor}
    end
  end

  test "a cursor of the form before reads by changes, or with a date it cannot read, is invalid" do
    for i <- 1..2, do: lend("loan-#{i}", 1)
    {:ok, %{next: next}} = export(%{"view" => @view, "limit" => "1"})

    [format, version, key, read_at, nil] =
      next |> Base.url_decode64!(padding: false) |> Jason.decode!()

    assert read_at =~ ~r/Z\z/
    cursor = fn parts -> parts |> Jason.encode!() |> Base.url_encode64(padding: false) end

    for parts <- [
          [format, version, key],
          [format, version, key, "yesterday", nil],
          [format, version, key, read_at, 7],
          [format, version, key, read_at, nil, nil]
        ] do
      assert export(%{"view" => @view, "cursor" => cursor.(parts)}) == {:error, :invalid_cursor},
             inspect(parts)
    end
  end

  test "the first page deletes the removed keys older than 14 days, and the record begins after them" do
    lend("loan-1", 1)
    Repo.query!("UPDATE ehos_contract_view_records SET begins_at = now() - interval '30 days'")

    Repo.query!(
      """
      INSERT INTO ehos_contract_removed_keys (view_table, key, removed_at)
      VALUES ($1, '{"shelf": 9, "loan_id": "old"}', clock_timestamp() - interval '15 days'),
             ($1, '{"shelf": 9, "loan_id": "recent"}', clock_timestamp() - interval '13 days')
      """,
      [@view]
    )

    given = read_at(read(nil))

    assert Repo.query!(
             "SELECT key ->> 'loan_id' FROM ehos_contract_removed_keys WHERE view_table = $1",
             [@view]
           ).rows == [["recent"]]

    [begins_at, _last] = record()
    assert DateTime.diff(elem(DateTime.from_iso8601(given), 1), begins_at, :day) == 14
  end

  test "the first page deletes at most 10,000 of the old keys, so a long backlog drains over reads" do
    lend("loan-1", 1)

    Repo.query!(
      """
      INSERT INTO ehos_contract_removed_keys (view_table, key, removed_at)
      SELECT $1, jsonb_build_object('shelf', 9, 'loan_id', 'old-' || i),
             clock_timestamp() - interval '15 days'
      FROM generate_series(1, 10001) AS i
      """,
      [@view]
    )

    old = fn ->
      Repo.query!(
        "SELECT count(*) FROM ehos_contract_removed_keys WHERE view_table = $1",
        [@view]
      ).rows
    end

    read(nil)
    assert old.() == [[1]]
    read(nil)
    assert old.() == [[0]]
  end

  test "a cursor of a read by changes for a table that keeps no record is unknown_since" do
    for i <- 1..2, do: lend("loan-#{i}", 1)
    {:ok, %{next: next}} = export(%{"view" => @view, "limit" => "1"})

    [format, version, key, read_at, nil] =
      next |> Base.url_decode64!(padding: false) |> Jason.decode!()

    {_record, unrecord} = EhosContract.ReadModelTable.recording(@view, [:shelf, :loan_id])
    Enum.each(unrecord, &Repo.query!/1)

    cursor =
      [format, version, key, read_at, read_at]
      |> Jason.encode!()
      |> Base.url_encode64(padding: false)

    assert export(%{"view" => @view, "cursor" => cursor}) == {:error, :unknown_since}
  end
end
