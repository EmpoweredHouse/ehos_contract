defmodule EhosContract.ViewChangesTest do
  @moduledoc """
  The record of changes of a read model that leaves to EHOS's reader: the database dates
  each insert and update of a row when it is written, and keeps the key of each row that
  leaves the table, whoever writes it: dispatch, a runner's step, `forget/2`, a rebuild
  or SQL by hand. `TRUNCATE` starts the record again. `ExportRig` is the material; its
  tables keep the record from their migration.
  """

  use EhosContract.DataCase, async: false

  @moduletag :capture_log

  alias EhosContract.{Actor, Implementations, Subscription, Testing}
  alias ExportRig.Loans
  alias ExportRig.Loans.Commands.Lend

  @clerk Actor.credential("u-clerk", ["export_rig.lend"])
  @officer Actor.credential("u-officer", [])

  @shelf "export_rig.loans:read_model:shelf_list"
  @borrowers "export_rig.loans:read_model:borrowers"

  defp lend(loan, shelf, borrower, name \\ "Anna") do
    {:ok, _} =
      EhosContract.dispatch(
        Loans,
        %Lend{loan_id: loan, shelf: shelf, borrower_id: borrower, name: name},
        actor: @clerk
      )
  end

  defp one(sql, params \\ []), do: Repo.query!(sql, params).rows |> List.first() |> List.first()

  # When the test's transaction began, which `now()` gives in every statement of it.
  defp began, do: one("SELECT now()")
  defp clock, do: one("SELECT clock_timestamp()")

  defp changed_at(table, loan),
    do: one("SELECT ehos_changed_at FROM #{table} WHERE loan_id = $1", [loan])

  defp removed(table) do
    Repo.query!(
      "SELECT key, removed_at FROM ehos_contract_removed_keys WHERE view_table = $1 ORDER BY key",
      [table]
    ).rows
  end

  defp removed_keys(table), do: Enum.map(removed(table), &hd/1)

  defp begins_at(table),
    do: one("SELECT begins_at FROM ehos_contract_view_records WHERE view_table = $1", [table])

  defp later?(a, b), do: DateTime.compare(a, b) == :gt

  describe "each writer dates the rows it writes" do
    test "dispatch, when it writes the row, and not when its transaction began" do
      Process.sleep(20)
      lend("loan-1", 1, "anna")

      assert DateTime.diff(changed_at("export_rig_shelf_list", "loan-1"), began(), :millisecond) >=
               20
    end

    test "a runner's step of an ordered read model" do
      Subscription.register!(Repo, [Implementations.consumer(@borrowers)])
      lend("loan-1", 1, "anna")
      before = clock()

      Testing.drain(only: @borrowers)

      assert later?(changed_at("export_rig_borrowers", "loan-1"), before)
    end

    test "forget/2, which blanks a personal value" do
      lend("loan-1", 1, "anna")
      lent = changed_at("export_rig_shelf_list", "loan-1")

      {:ok, :erased} = EhosContract.erase(:borrower, "anna", actor: @officer)

      assert later?(changed_at("export_rig_shelf_list", "loan-1"), lent)
    end

    test "SQL by hand, an update and a delete" do
      lend("loan-1", 1, "anna")
      lend("loan-2", 2, "bart")
      lent = changed_at("export_rig_shelf_list", "loan-1")

      Repo.query!("UPDATE export_rig_shelf_list SET note = 'by hand' WHERE loan_id = 'loan-1'")
      assert later?(changed_at("export_rig_shelf_list", "loan-1"), lent)

      Repo.query!("DELETE FROM export_rig_shelf_list WHERE loan_id = 'loan-2'")
      assert removed_keys("export_rig_shelf_list") == [%{"shelf" => 2, "loan_id" => "loan-2"}]
    end

    test "a rebuild dates each row again, and keeps the key of a row that did not come back" do
      Subscription.register!(Repo, [Implementations.consumer(@shelf)])
      lend("loan-1", 1, "anna")

      Repo.query!(
        "INSERT INTO export_rig_shelf_list (shelf, loan_id, borrower_id) VALUES (9, 'loan-9', 'x')"
      )

      before = clock()
      :ok = Subscription.rebuild(Repo, @shelf)
      Testing.drain(only: @shelf)

      assert later?(changed_at("export_rig_shelf_list", "loan-1"), before)
      assert %{"shelf" => 9, "loan_id" => "loan-9"} in removed_keys("export_rig_shelf_list")
    end
  end

  describe "a row that leaves the table leaves its key" do
    test "in the form of its key's columns, with the time it left" do
      lend("loan-1", 1, "anna")
      before = clock()

      Repo.query!("DELETE FROM export_rig_shelf_list")

      assert [[%{"shelf" => 1, "loan_id" => "loan-1"}, at]] = removed("export_rig_shelf_list")
      assert later?(at, before)
    end

    test "an update that changes the key leaves the old key; one that keeps it leaves none" do
      lend("loan-1", 1, "anna")

      Repo.query!("UPDATE export_rig_shelf_list SET note = 'kept'")
      assert removed("export_rig_shelf_list") == []

      Repo.query!("UPDATE export_rig_shelf_list SET shelf = 2")

      assert removed_keys("export_rig_shelf_list") == [%{"shelf" => 1, "loan_id" => "loan-1"}]
      assert one("SELECT shelf FROM export_rig_shelf_list") == 2
    end

    test "a key that comes back keeps its removed key, older than the row; one that leaves again moves it" do
      lend("loan-1", 1, "anna")
      Repo.query!("DELETE FROM export_rig_shelf_list")
      [[_key, first]] = removed("export_rig_shelf_list")

      Repo.query!(
        "INSERT INTO export_rig_shelf_list (shelf, loan_id, borrower_id) VALUES (1, 'loan-1', 'anna')"
      )

      assert later?(changed_at("export_rig_shelf_list", "loan-1"), first)
      assert [[_key, ^first]] = removed("export_rig_shelf_list")

      Repo.query!("DELETE FROM export_rig_shelf_list")
      assert [[_key, again]] = removed("export_rig_shelf_list")
      assert later?(again, first)
    end
  end

  # A key can hold a time, and `to_jsonb` writes a `timestamptz` in the session's time
  # zone: one instant, left once by the application and once in a person's session in
  # another zone, would be two keys.
  test "a key that holds a time is kept in UTC, whatever the session's time zone" do
    Repo.query!("CREATE TABLE view_changes_times (at timestamptz PRIMARY KEY)")
    {record, _unrecord} = EhosContract.ReadModelTable.recording("view_changes_times", [:at])
    Enum.each(record, &Repo.query!/1)

    for zone <- ["Europe/Warsaw", "UTC"] do
      Repo.query!("SET LOCAL timezone TO '#{zone}'")
      Repo.query!("INSERT INTO view_changes_times (at) VALUES ('2026-12-21 14:05:00+00')")
      Repo.query!("DELETE FROM view_changes_times")
    end

    assert removed_keys("view_changes_times") == [%{"at" => "2026-12-21T14:05:00+00:00"}]
  end

  describe "the record starts again" do
    test "at TRUNCATE, which keeps no removed key" do
      lend("loan-1", 1, "anna")
      lend("loan-2", 2, "bart")
      Repo.query!("DELETE FROM export_rig_shelf_list WHERE loan_id = 'loan-2'")
      before = clock()

      Repo.query!("TRUNCATE export_rig_shelf_list")

      assert removed("export_rig_shelf_list") == []
      assert later?(begins_at("export_rig_shelf_list"), before)
    end
  end

  test "each table of a view that leaves is dated by the clock, and has its record" do
    for table <- ~w(export_rig_shelf_list export_rig_borrowers export_rig_branches
                    export_rig_loan_cards) do
      assert one(
               "SELECT column_default FROM information_schema.columns " <>
                 "WHERE table_name = $1 AND column_name = 'ehos_changed_at'",
               [table]
             ) == "clock_timestamp()",
             table

      assert %DateTime{} = begins_at(table)
    end
  end
end
