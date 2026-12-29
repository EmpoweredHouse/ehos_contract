defmodule EhosContract.EiExportChangesCommitsTest do
  @moduledoc """
  Reads of the export by changes against writers that overlap them, on real commits.
  The first page reads the clock, then looks for a transaction that is writing to the
  view, and gives way while one is; a row is dated by the clock when it is written, not
  when its transaction began. So a change that the first page cannot see has a date at
  or after the `read_at` it gives, and the next read takes it.

  The judge is a mirror that only the export fills, over 20 nights, as EHOS's connector
  fills its table: a whole read on the first night, after `unknown_since` and every 7th
  night, a read by changes on the others, each asked again when it is `busy`. Writers on
  connections of their own insert, update, delete, change a key, erase, truncate,
  rebuild and dispatch while the night's read runs, and hold their commits open for
  random times, some longer than the page's 2 seconds. After the night's writers have
  committed, a quiet read by changes follows, and the mirror then equals the view row
  for row. The sandbox cannot show any of it: its one connection serialises everything.
  So this runs on `EhosContract.CommitRepo`, with `:repo` pointed at it.
  """

  use ExUnit.Case, async: false

  @moduletag :capture_log

  import Ecto.Query

  alias EhosContract.CommitRepo, as: Repo
  alias EhosContract.{Actor, Implementations, Subscription, SubscriptionRecord}
  alias ExportRig.Loans
  alias ExportRig.Loans.Commands.Lend

  @shelf "export_rig.loans:read_model:shelf_list"
  @view "export_rig_shelf_list"
  @borrowers for i <- 1..4, do: "b-#{i}"
  @clerk Actor.credential("u-clerk", ["export_rig.lend"])
  @reader Actor.credential("recipient-1", ["ehos_export"], %{
            "ehos_export" => %{"view" => [@view]}
          })

  setup do
    previous = Application.fetch_env!(:ehos_contract, :repo)
    Application.put_env(:ehos_contract, :repo, Repo)
    on_exit(fn -> Application.put_env(:ehos_contract, :repo, previous) end)

    Repo.delete_all(from(s in SubscriptionRecord, where: s.name == @shelf))
    consumer = Implementations.consumer(@shelf)
    Subscription.register!(Repo, [consumer])

    Repo.update_all(from(s in SubscriptionRecord, where: s.name == @shelf),
      set: [status: "running", version: consumer.version]
    )

    fresh!()

    on_exit(fn ->
      Repo.delete_all(from(s in SubscriptionRecord, where: s.name == @shelf))
      fresh!()

      # A dispatch commits a data key for its borrower. `Personal.rewrap!/2`, which
      # `RewrapCommitsTest` runs on this repo, takes every key there and cannot unwrap these.
      Repo.delete_all(
        from(k in "ehos_contract_subject_keys",
          where: k.subject_type == "borrower" and k.subject_id in ^@borrowers
        )
      )
    end)
  end

  # An empty view whose record begins now and has given out no date.
  defp fresh! do
    Repo.query!("TRUNCATE #{@view}")

    Repo.query!(
      "UPDATE ehos_contract_view_records SET last_read_at = NULL WHERE view_table = $1",
      [@view]
    )
  end

  defp export(input), do: EhosContract.call({:query, "ehos_export"}, input, actor: @reader)

  defp insert(loan, shelf \\ 1, borrower \\ "b-1") do
    Repo.query!(
      "INSERT INTO #{@view} (shelf, loan_id, borrower_id, name) VALUES ($1, $2, $3, 'Anna')",
      [shelf, loan, borrower]
    )
  end

  # Every page of one read, `{:ok, pages}`, or the first refusal. `pause` is the time
  # between two pages, in which writers go on.
  defp read(since, limit \\ 500, pause \\ 0) do
    first = %{"view" => @view, "limit" => Integer.to_string(limit)}
    first = if since, do: Map.put(first, "since", since), else: first
    pages(first, limit, pause, [])
  end

  defp pages(input, limit, pause, acc) do
    case export(input) do
      {:ok, %{next: nil} = page} ->
        {:ok, Enum.reverse([page | acc])}

      {:ok, page} ->
        Process.sleep(pause)
        next = %{"view" => @view, "limit" => Integer.to_string(limit), "cursor" => page.next}
        pages(next, limit, pause, [page | acc])

      {:error, _reason} = refused ->
        refused
    end
  end

  defp keys(pages), do: for(page <- pages, row <- page.rows, do: row["key"])

  # How long a test waits to hear from its writer, which first takes a connection of its
  # own: on a loaded machine that takes longer than assert_receive's 100 ms. The wait ends
  # as soon as the message comes.
  @heard 5_000

  defp writer(fun) do
    test = self()

    Task.async(fn ->
      Repo.transaction(fn ->
        fun.(test)

        receive do
          :commit -> :ok
        end
      end)
    end)
  end

  describe "a writer that overlaps the first page" do
    test "began before it and writes after it: the next read by changes takes its row" do
      began =
        writer(fn test ->
          Repo.query!("SELECT 1")
          send(test, :began)

          receive do
            :write -> insert("loan-a")
          end
        end)

      assert_receive :began, @heard
      insert("loan-b")
      assert {:ok, [%{read_at: read_at}] = whole} = read(nil)
      assert keys(whole) == [[1, "loan-b"]]

      send(began.pid, :write)
      send(began.pid, :commit)
      Task.await(began)

      assert {:ok, pages} = read(read_at)
      assert keys(pages) == [[1, "loan-a"]]
    end

    test "wrote before it and commits while the page looks: the read or the next takes its row" do
      assert {:ok, [%{read_at: since}]} = read(nil)

      wrote =
        writer(fn test ->
          insert("loan-a")
          send(test, :written)
        end)

      assert_receive :written, @heard
      reading = Task.async(fn -> read(since) end)
      Process.sleep(300)
      send(wrote.pid, :commit)
      Task.await(wrote)

      assert {:ok, pages} = Task.await(reading)
      assert {:ok, next} = read(List.last(pages).read_at)
      assert [1, "loan-a"] in (keys(pages) ++ keys(next))
    end

    test "holds the view past 2 seconds: a read by changes is busy, and a whole read has no date" do
      assert {:ok, [%{read_at: since}]} = read(nil)

      holding =
        writer(fn test ->
          insert("loan-a")
          send(test, :written)
        end)

      assert_receive :written, @heard
      assert export(%{"view" => @view, "since" => since}) == {:error, {:not_ready, :busy}}
      assert {:ok, %{read_at: nil, rows: [], next: nil}} = export(%{"view" => @view})

      send(holding.pid, :commit)
      Task.await(holding)
    end
  end

  test "the first page deletes no old key a writer holds, and does not wait for it" do
    insert("loan-1")

    Repo.query!(
      """
      INSERT INTO ehos_contract_removed_keys (view_table, key, removed_at)
      VALUES ($1, '{"shelf": 9, "loan_id": "old"}', clock_timestamp() - interval '15 days')
      """,
      [@view]
    )

    holder =
      writer(fn test ->
        Repo.query!(
          "SELECT 1 FROM ehos_contract_removed_keys WHERE view_table = $1 FOR UPDATE",
          [@view]
        )

        send(test, :holding)
      end)

    assert_receive :holding, @heard
    assert {:ok, %{read_at: read_at}} = export(%{"view" => @view})
    assert read_at != nil
    send(holder.pid, :commit)
    Task.await(holder)

    assert Repo.query!(
             "SELECT key ->> 'loan_id' FROM ehos_contract_removed_keys WHERE view_table = $1",
             [@view]
           ).rows == [["old"]]
  end

  describe "the judge" do
    @describetag timeout: 300_000

    test "a mirror that only the export fills equals the view after each of 20 nights" do
      for i <- 1..12, do: insert("seed-#{i}", rem(i, 3) + 1, "b-#{rem(i, 4) + 1}")

      start = %{
        mirror: %{},
        date: nil,
        whole_night: nil,
        differs: [],
        busy: 0,
        skipped: 0,
        whole: 0,
        changes: 0,
        unknown: 0
      }

      result = Enum.reduce(1..20, start, &night/2)

      assert result.differs == [], inspect(Map.delete(result, :mirror))
    end
  end

  # Writers start inside their transactions and write after a while, so that a
  # transaction can begin before the night's first page and write after it, or write
  # before it and commit after it. Each night has a quiet read after its writers.
  defp night(n, state) do
    writers = for i <- 1..6, do: Task.async(fn -> write(n, i) end)
    Process.sleep(Enum.random(50..400))
    state = take(state, n, 25)
    Enum.each(writers, &Task.await(&1, 15_000))
    state = take(state, n, 0)

    if state.mirror == view(), do: state, else: %{state | differs: [n | state.differs]}
  end

  defp take(state, n, pause) do
    whole? = state.date == nil or n - state.whole_night >= 7

    case attempt(state, whole?, pause, 4) do
      {:ok, pages, whole?, state} -> landed(state, n, pages, whole?)
      {:busy, state} -> %{state | skipped: state.skipped + 1}
    end
  end

  # As EHOS's connector asks: 4 times, with a wait between, and at once whole after an
  # unknown date.
  defp attempt(state, _whole?, _pause, 0), do: {:busy, state}

  defp attempt(state, whole?, pause, tries) do
    case read(if(whole?, do: nil, else: state.date), 3, pause) do
      {:ok, pages} ->
        {:ok, pages, whole?, state}

      {:error, :unknown_since} ->
        attempt(%{state | unknown: state.unknown + 1}, true, pause, tries)

      {:error, {:not_ready, :busy}} ->
        Process.sleep(200)
        attempt(%{state | busy: state.busy + 1}, whole?, pause, tries - 1)
    end
  end

  # A finished read lands whole or by key: rows written, removed keys deleted.
  defp landed(state, n, pages, whole?) do
    rows = for page <- pages, row <- page.rows, into: %{}, do: {row["key"], row["values"]}
    removed = for page <- pages, key <- page.removed, do: key

    state =
      if whole?,
        do: %{state | mirror: rows, whole: state.whole + 1, whole_night: n},
        else: %{
          state
          | mirror: state.mirror |> Map.drop(removed) |> Map.merge(rows),
            changes: state.changes + 1
        }

    %{state | date: hd(pages).read_at}
  end

  defp view do
    for [shelf, loan, borrower, name] <-
          Repo.query!("SELECT shelf, loan_id, borrower_id, name FROM #{@view}").rows,
        into: %{} do
      values = %{"shelf" => shelf, "loan_id" => loan, "borrower_id" => borrower, "name" => name}
      {[shelf, loan], values}
    end
  end

  defp write(n, i) do
    op = op(n, i)
    hold = if :rand.uniform(100) <= 8, do: Enum.random(2_100..2_500), else: Enum.random(0..300)

    Repo.transaction(fn ->
      Repo.query!("SELECT 1")
      Process.sleep(Enum.random(0..400))
      run(op, n, i)
      Process.sleep(hold)
      if :rand.uniform(10) == 1, do: Repo.rollback(:undone)
    end)
  rescue
    # Two writers that wait for each other's rows: the database ends one, which then
    # wrote nothing.
    _deadlock in Postgrex.Error -> :ended
  end

  defp op(n, 1) when n in [6, 16], do: :truncate
  defp op(11, 1), do: :rebuild
  defp op(_n, _i), do: Enum.random([:insert, :insert, :update, :delete, :key, :erase, :dispatch])

  @one "SELECT shelf, loan_id FROM #{@view} ORDER BY random() LIMIT 1 FOR UPDATE SKIP LOCKED"

  defp run(:insert, n, i),
    do: insert("loan-#{n}-#{i}", Enum.random(1..3), "b-#{Enum.random(1..4)}")

  defp run(:update, n, i),
    do:
      Repo.query!("UPDATE #{@view} SET name = $1 WHERE (shelf, loan_id) IN (#{@one})", [
        "Name #{n}-#{i}"
      ])

  defp run(:delete, _n, _i),
    do: Repo.query!("DELETE FROM #{@view} WHERE (shelf, loan_id) IN (#{@one})")

  defp run(:key, n, i),
    do:
      Repo.query!(
        "UPDATE #{@view} SET loan_id = loan_id || $1 WHERE (shelf, loan_id) IN (#{@one})",
        ["-#{n}-#{i}"]
      )

  defp run(:erase, _n, _i),
    do:
      Repo.query!("UPDATE #{@view} SET name = NULL WHERE borrower_id = $1", [
        "b-#{Enum.random(1..4)}"
      ])

  defp run(:truncate, _n, _i), do: Repo.query!("TRUNCATE #{@view}")

  defp run(:rebuild, n, _i) do
    :ok = ExportRig.ShelfList.reset()
    for k <- 1..3, do: insert("loan-#{n}-r#{k}", k, "b-#{k}")
  end

  defp run(:dispatch, n, i) do
    {:ok, _} =
      EhosContract.dispatch(
        Loans,
        %Lend{
          loan_id: "lent-#{n}-#{i}-#{System.unique_integer([:positive])}",
          shelf: Enum.random(1..3),
          borrower_id: Enum.random(@borrowers),
          name: "Anna"
        },
        actor: @clerk
      )
  end

  # The writer deletes a row and commits while the migration that takes the record away
  # waits for it: the key that its trigger kept goes too, since no read would delete it.
  test "a record taken away while a row leaves keeps no key of it" do
    table = "unrecorded_under_a_writer"
    {record, unrecord} = EhosContract.ReadModelTable.recording(table, [:id])
    drop = fn -> Repo.query!("DROP TABLE IF EXISTS #{table}") end
    kept = "SELECT count(*) FROM ehos_contract_removed_keys WHERE view_table = $1"

    drop.()
    Repo.query!("CREATE TABLE #{table} (id text PRIMARY KEY)")

    on_exit(fn ->
      Repo.query!("DELETE FROM ehos_contract_removed_keys WHERE view_table = $1", [table])
      Repo.query!("DELETE FROM ehos_contract_view_records WHERE view_table = $1", [table])
      drop.()
    end)

    Enum.each(record, &Repo.query!/1)
    Repo.query!("INSERT INTO #{table} (id) VALUES ('person-1')")
    test = self()

    writer =
      Task.async(fn ->
        Repo.transaction(fn ->
          Repo.query!("DELETE FROM #{table}")
          send(test, :deleted)
          receive do: (:commit -> :ok)
        end)
      end)

    assert_receive :deleted, 5_000

    migration =
      Task.async(fn -> Repo.transaction(fn -> Enum.each(unrecord, &Repo.query!/1) end) end)

    waits =
      "SELECT count(*) FROM pg_locks WHERE NOT granted AND relation = '#{table}'::regclass"

    assert eventually(fn -> Repo.query!(waits).rows == [[1]] end), "the migration waits"
    send(writer.pid, :commit)
    assert {:ok, :ok} = Task.await(writer)
    assert {:ok, :ok} = Task.await(migration)
    assert Repo.query!(kept, [table]).rows == [[0]]
  end

  defp eventually(fun, left \\ 250) do
    cond do
      fun.() -> true
      left == 0 -> false
      true -> Process.sleep(20) && eventually(fun, left - 1)
    end
  end
end
