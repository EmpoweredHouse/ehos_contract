defmodule EhosContract.ReadModelTablesTest do
  @moduledoc """
  #493: **a read model's table, checked against its contract.**
  `EhosContract.Testing.assert_read_model_tables/1` reads the table from the database
  and fails on what no row written through `Row` would fit: a missing table or
  column, a column of another type, a required field's column that takes `NULL`, a
  primary key that is not the key, a column of the projection's own that refuses a
  row. Each table here is created inside the test's transaction.
  """

  use EhosContract.DataCase, async: false

  import EhosContract.DslCase, only: [compile: 2]

  alias EhosContract.Testing

  @table "table_check_visits"
  @contract EhosContract.Fixtures.TableCheck.Contract
  @rooms EhosContract.Fixtures.TableCheck.Rooms

  setup_all do
    unless Code.ensure_loaded?(@contract) do
      compile(
        """
        defmodule EhosContract.Fixtures.TableCheck.Domain do
          use EhosContract.Domain, name: :table_check, language: :en

          subdomain :core, "Core", type: :core
          context :visits, "Visits", subdomain: :core
          actor :reception, :human, "Reception"
          subject :member, "Member"

          value :money, :integer, unit: :cents
          value :codes, {:list, :string}

          value :address do
            field :street, :string
          end
        end

        defmodule #{inspect(@contract)} do
          use EhosContract.Contract,
            domain: EhosContract.Fixtures.TableCheck.Domain,
            context: :visits,
            id: "table_check.visits"

          aggregate :visit, "Visit" do
            identity :visit_id
            command :close_visit, "Closing a visit", by: :reception, emits: :visit_closed
            event :visit_closed, "Visit closed"
          end

          read_model :visits, "Visits", projects: :visit_closed,
            table: "#{@table}", key: :visit_id do
            field :visit_id, :id
            field :status, {:enum, [:open, :closed]}
            field :paid, :money
            field :closed_at, :timestamp, optional: true
            field :tags, {:list, :string}, optional: true
            field :address, :address, optional: true
            field :member_id, :id, subject: :member
            field :name, :string, personal: :member_id
            field :code_lists, {:list, :codes}, optional: true
          end
        end

        defmodule EhosContract.Fixtures.TableCheck.Rooms do
          use EhosContract.Contract,
            domain: EhosContract.Fixtures.TableCheck.Domain,
            context: :visits,
            id: "table_check.rooms"

          aggregate :room, "Room" do
            identity :room_id
            command :open_room, "Opening a room", by: :reception, emits: :room_opened
            event :room_opened, "Room opened"
          end

          read_model :rooms, "Rooms", projects: :room_opened,
            table: "TableCheckRooms", key: :room_id, ei: :rows do
            field :room_id, :id
          end
        end
        """,
        "table_check.ex"
      )
    end

    :ok
  end

  # The table the contract needs, with one column replaced, dropped or added.
  defp create!(change \\ fn columns -> columns end) do
    columns =
      change.([
        "visit_id text PRIMARY KEY",
        "status text NOT NULL",
        "paid bigint NOT NULL",
        "closed_at timestamp(6)",
        "tags text[]",
        "address jsonb",
        "member_id text NOT NULL",
        "name text",
        "code_lists text[][]"
      ])

    Repo.query!("CREATE TABLE #{@table} (#{Enum.join(columns, ", ")})")
  end

  # The rooms' table with its record of changes, as `record_changes/2` adds it.
  defp rooms! do
    Repo.query!(~s|CREATE TABLE "TableCheckRooms" (room_id text PRIMARY KEY)|)
    {up, _down} = EhosContract.ReadModelTable.recording("TableCheckRooms", [:room_id])
    Enum.each(up, &Repo.query!/1)
  end

  # `contract` as it is with no read model marked for EHOS's reader.
  defp unmarked(contract) do
    model = EhosContract.Model.fetch(contract)
    %{model | read_models: Enum.map(model.read_models, &Map.delete(&1, :ei))}
  end

  defp replace(columns, name, by),
    do: Enum.map(columns, &if(String.starts_with?(&1, name <> " "), do: by, else: &1))

  defp failure, do: assert_raise(ExUnit.AssertionError, fn -> check() end).message
  defp check, do: Testing.assert_read_model_tables([@contract])

  test "a table that fits its contract passes" do
    create!()
    assert check() == :ok
  end

  test "a personal field's column takes NULL though the field is required" do
    create!(&replace(&1, "name", "name text"))
    assert check() == :ok
  end

  test "a column of the projection's own passes when it takes NULL or fills itself" do
    create!(
      &(&1 ++
          [
            "note text",
            "position bigint NOT NULL DEFAULT 0",
            "seq bigint GENERATED ALWAYS AS IDENTITY"
          ])
    )

    assert check() == :ok
  end

  test "a missing table" do
    assert failure() =~
             "read model :visits of #{inspect(@contract)}: table \"#{@table}\" does not exist"
  end

  test "a missing column, a column of another type, and a required field's column that takes NULL" do
    create!(fn columns ->
      columns
      |> Enum.reject(&String.starts_with?(&1, "tags "))
      |> replace("paid", "paid text NOT NULL")
      |> replace("status", "status text")
    end)

    message = failure()
    assert message =~ "column tags is missing"

    assert message =~
             "column paid is text, and the field is :integer, stored as int8 or int4 or int2"

    assert message =~ "column status takes NULL, and the field is required"
    refute message =~ "column name"
  end

  test "a list and a value made of fields need their own column types" do
    create!(fn columns ->
      columns |> replace("tags", "tags text") |> replace("address", "address text")
    end)

    message = failure()
    assert message =~ "column tags is text, and the field is {:array, :string}"
    assert message =~ "column address is text, and the field is :map, stored as jsonb or json"
  end

  test "a primary key that is not the key" do
    create!(fn columns ->
      columns
      |> replace("visit_id", "visit_id text NOT NULL")
      |> replace("member_id", "member_id text PRIMARY KEY")
    end)

    assert failure() =~
             ~s|its primary key is ["member_id"], and the read model's key is ["visit_id"]|
  end

  # Ecto quotes the name, so the table is `"TableCheckRooms"`, found by its exact name.
  test "a table named with capitals is found, its primary key with it" do
    rooms!()
    assert Testing.assert_read_model_tables([@rooms]) == :ok
  end

  # The rooms leave to EHOS's reader, and the visits do not: their contract does not mark
  # them.
  describe "a table of a read model that leaves keeps a record of changes" do
    defp rooms_failure,
      do:
        assert_raise(ExUnit.AssertionError, fn -> Testing.assert_read_model_tables([@rooms]) end).message

    test "and fails without one, saying which call adds it" do
      Repo.query!(~s|CREATE TABLE "TableCheckRooms" (room_id text PRIMARY KEY)|)

      message = rooms_failure()

      assert message =~
               "read model :rooms of #{inspect(@rooms)}: it leaves to EHOS's reader, and its " <>
                 "table keeps no record of changes"

      assert message =~ "column ehos_changed_at is missing"

      assert message =~
               "EhosContract.Migrations.record_changes(:TableCheckRooms, key: [:room_id])"

      assert message =~ "mix ehos_contract.gen.migration --all"
    end

    test "and fails on storage before version 9, saying that it comes first" do
      Repo.query!(~s|CREATE TABLE "TableCheckRooms" (room_id text PRIMARY KEY)|)
      Repo.query!("ALTER TABLE ehos_contract_view_records RENAME TO not_there_yet")

      message = rooms_failure()

      assert message =~
               "the engine's storage is below version 9, which EhosContract.Migrations.up(version: 9) adds"

      assert message =~ "Add a migration that calls EhosContract.Migrations.record_changes"
    end

    test "and fails when a trigger is missing or names another key, or its row is gone" do
      rooms!()
      Repo.query!(~s|DROP TRIGGER ehos_contract_removed ON "TableCheckRooms"|)
      assert rooms_failure() =~ "trigger ehos_contract_removed is missing"

      Repo.query!("""
      CREATE TRIGGER ehos_contract_removed AFTER DELETE ON "TableCheckRooms" FOR EACH ROW
      EXECUTE FUNCTION ehos_contract_view_removed('TableCheckRooms', 'other')
      """)

      assert rooms_failure() =~
               ~s|trigger ehos_contract_removed calls ehos_contract_view_removed with | <>
                 ~s|["TableCheckRooms", "other"]|

      Repo.query!(~s|DROP TRIGGER ehos_contract_removed ON "TableCheckRooms"|)
      {up, _down} = EhosContract.ReadModelTable.recording("TableCheckRooms", [:room_id])
      Repo.query!(Enum.find(up, &(&1 =~ "CREATE TRIGGER ehos_contract_removed ")))
      Repo.query!("DELETE FROM ehos_contract_view_records WHERE view_table = 'TableCheckRooms'")

      assert rooms_failure() =~ "it has no row in ehos_contract_view_records"
    end

    test "and passes once record_changes runs again with the key, over a record of another key" do
      rooms!()
      Repo.query!(~s|DROP TRIGGER ehos_contract_removed ON "TableCheckRooms"|)

      Repo.query!("""
      CREATE TRIGGER ehos_contract_removed AFTER DELETE ON "TableCheckRooms" FOR EACH ROW
      EXECUTE FUNCTION ehos_contract_view_removed('TableCheckRooms', 'other')
      """)

      assert rooms_failure() =~ "Add a migration that calls"
      {up, _down} = EhosContract.ReadModelTable.recording("TableCheckRooms", [:room_id])
      Enum.each(up, &Repo.query!/1)
      assert Testing.assert_read_model_tables([@rooms]) == :ok
    end

    test "and the record fails over a column ehos_changed_at that the host added" do
      Repo.query!(
        ~s|CREATE TABLE "TableCheckRooms" (room_id text PRIMARY KEY, | <>
          ~s|ehos_changed_at timestamptz NOT NULL)|
      )

      {up, _down} = EhosContract.ReadModelTable.recording("TableCheckRooms", [:room_id])

      assert %Postgrex.Error{postgres: %{code: :duplicate_column}} =
               catch_error(Enum.each(up, &Repo.query!/1))
    end

    test "and a read model that does not leave needs none" do
      create!()
      assert check() == :ok
    end

    test "and one whose mark was taken away needs none, whether its table still keeps one" do
      unmarked = unmarked(@rooms)
      Repo.query!(~s|CREATE TABLE "TableCheckRooms" (room_id text PRIMARY KEY)|)
      assert Testing.assert_read_model_tables([unmarked]) == :ok

      {up, _down} = EhosContract.ReadModelTable.recording("TableCheckRooms", [:room_id])
      Enum.each(up, &Repo.query!/1)
      assert Testing.assert_read_model_tables([unmarked]) == :ok
    end

    test "as the export rig's tables do" do
      assert Testing.assert_read_model_tables([ExportRig.Loans]) == :ok
    end
  end

  test "a column of the projection's own that refuses a row written through Row" do
    create!(&(&1 ++ ["position bigint NOT NULL"]))

    assert failure() =~
             "column position is not a field of the read model, and is NOT NULL with no default"
  end

  describe "mix ehos_contract.gen.migration" do
    setup do
      Mix.shell(Mix.Shell.Process)
      on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
    end

    test "finds a table two read models name, whatever its case" do
      [visits] = EhosContract.ReadModelTable.of([@contract])
      other = %{visits | contract: Other, read_model: :copies, table: String.upcase(@table)}

      assert EhosContract.ReadModelTable.shared([visits, other]) == [
               {@table, ["#{inspect(@contract)}:visits", "Other:copies"]}
             ]

      assert EhosContract.ReadModelTable.shared([visits]) == []
    end

    test "a migration records a table's changes only by its whole name" do
      recorded_by? = &EhosContract.ReadModelTable.recorded_by?("visits", [&1])

      assert recorded_by?.("EhosContract.Migrations.record_changes(:visits, key: [:id])")
      assert recorded_by?.(~s|EhosContract.Migrations.record_changes("visits", key: [:id])|)
      refute recorded_by?.("EhosContract.Migrations.record_changes(:visits_archive, key: [:id])")
    end

    test "a migration that takes the record away counts, and the last one decides" do
      record = "def change, do: EhosContract.Migrations.record_changes(:visits, key: [:id])"
      unrecord = "def change, do: EhosContract.Migrations.unrecord_changes(:visits, key: [:id])"
      other = "def change, do: EhosContract.Migrations.unrecord_changes(:rooms, key: [:id])"

      # Up first, as a migration is written: its first call is what it does.
      taken_away = """
      def up, do: EhosContract.Migrations.unrecord_changes(:visits, key: [:id])
      def down, do: EhosContract.Migrations.record_changes(:visits, key: [:id])
      """

      recorded_by? = &EhosContract.ReadModelTable.recorded_by?("visits", &1)

      refute recorded_by?.([unrecord])
      refute recorded_by?.([record, unrecord])
      refute recorded_by?.([record, taken_away])
      assert recorded_by?.([record, unrecord, record])
      assert recorded_by?.([record, other])
    end

    @tag :tmp_dir
    test "a table of a read model that leaves is created with its record of changes",
         %{tmp_dir: dir} do
      Mix.Tasks.EhosContract.Gen.Migration.run([
        inspect(@rooms),
        "rooms",
        "--migrations-path",
        dir
      ])

      assert [path] = Path.wildcard(Path.join(dir, "*_create_TableCheckRooms.exs"))
      source = File.read!(path)

      assert source =~
               ~s|EhosContract.Migrations.record_changes(:TableCheckRooms, key: [:room_id])|

      [{module, _}] = Code.compile_file(path)
      :ok = Ecto.Migrator.up(Repo, 20_261_222_120_001, module, log: false, migration_lock: false)

      assert Testing.assert_read_model_tables([@rooms]) == :ok
    end

    @tag :tmp_dir
    test "a table created before gets a migration that records its changes", %{tmp_dir: dir} do
      Repo.query!(~s|CREATE TABLE "TableCheckRooms" (room_id text PRIMARY KEY)|)
      [rooms] = EhosContract.ReadModelTable.of([@rooms])
      module = Module.concat([__MODULE__, RecordRooms])
      path = Path.join(dir, "20261222120002_record_changes_TableCheckRooms.exs")
      File.write!(path, EhosContract.ReadModelTable.record_migration(rooms, module))

      [{^module, _}] = Code.compile_file(path)
      :ok = Ecto.Migrator.up(Repo, 20_261_222_120_002, module, log: false, migration_lock: false)
      assert Testing.assert_read_model_tables([@rooms]) == :ok

      :ok =
        Ecto.Migrator.down(Repo, 20_261_222_120_002, module, log: false, migration_lock: false)

      assert rooms_failure() =~ "column ehos_changed_at is missing"
    end

    # Two read models with tables that a migration created; the contracts mark the rooms.
    @tag :tmp_dir
    test "--all records the table of a marked read model only, once", %{tmp_dir: dir} do
      configured([EhosContract.Fixtures.TableCheck.Domain, @contract, @rooms])

      File.write!(Path.join(dir, "20261201000000_create_tables.exs"), """
      create table(:#{@table}, primary_key: false) do
      create table(:TableCheckRooms, primary_key: false) do
      """)

      all = fn ->
        Mix.Tasks.EhosContract.Gen.Migration.run(["--all", "--migrations-path", dir])
        dir |> File.ls!() |> Enum.sort()
      end

      assert [_created, recorded] = all.()
      assert recorded =~ ~r/\A[0-9]{14}_record_changes_TableCheckRooms\.exs\z/

      assert File.read!(Path.join(dir, recorded)) =~
               "record_changes(:TableCheckRooms, key: [:room_id])"

      assert all.() == ["20261201000000_create_tables.exs", recorded]
      assert_received {:mix_shell, :info, ["every read model with a table has its migrations"]}

      # The mark went, a migration took the record away, and the mark is back.
      last = recorded |> String.slice(0, 14) |> String.to_integer()

      File.write!(
        Path.join(dir, "#{last + 1}_unrecord_rooms.exs"),
        "def change, do: EhosContract.Migrations.unrecord_changes(:TableCheckRooms, key: [:room_id])"
      )

      assert [_created, ^recorded, _unrecorded, again] = all.()
      assert again =~ ~r/\A[0-9]{14}_record_changes_TableCheckRooms_2\.exs\z/
      source = File.read!(Path.join(dir, again))
      assert source =~ "Migrations.RecordChanges_TableCheckRooms2 do"
      assert length(all.()) == 4

      # A third time, where a table of another name has the module that the next number gives.
      last = again |> String.slice(0, 14) |> String.to_integer()
      unrecord = "EhosContract.Migrations.unrecord_changes(:TableCheckRooms, key: [:room_id])"
      File.write!(Path.join(dir, "#{last + 1}_unrecord_rooms_again.exs"), unrecord)
      File.write!(Path.join(dir, "#{last + 2}_record_changes_TableCheckRooms3.exs"), "")
      assert List.last(all.()) =~ ~r/\A[0-9]{14}_record_changes_TableCheckRooms_4\.exs\z/
    end

    # The contracts an application configures, for the task to read.
    defp configured(modules) do
      :application.unload(:table_rig)

      :ok =
        :application.load(
          {:application, :table_rig,
           [description: ~c"rig", vsn: ~c"0", modules: modules, registered: [], applications: []]}
        )

      previous = Application.fetch_env!(:ehos_contract, :applications)
      Application.put_env(:ehos_contract, :applications, [:table_rig])

      on_exit(fn ->
        Application.put_env(:ehos_contract, :applications, previous)
        :application.unload(:table_rig)
        EhosContract.Registry.load!()
      end)
    end

    @tag :tmp_dir
    test "a migration takes the record of a table away, and gives it back", %{tmp_dir: dir} do
      rooms!()
      module = Module.concat([__MODULE__, UnrecordRooms])
      path = Path.join(dir, "20261229120000_unrecord_rooms.exs")

      File.write!(path, """
      defmodule #{inspect(module)} do
        use Ecto.Migration
        def change, do: EhosContract.Migrations.unrecord_changes(:TableCheckRooms, key: [:room_id])
      end
      """)

      [{^module, _}] = Code.compile_file(path)

      migrate =
        &apply(Ecto.Migrator, &1, [
          Repo,
          20_261_229_120_000,
          module,
          [log: false, migration_lock: false]
        ])

      Repo.query!(~s|INSERT INTO "TableCheckRooms" (room_id) VALUES ('r-1'), ('r-2')|)
      Repo.query!(~s|DELETE FROM "TableCheckRooms" WHERE room_id = 'r-1'|)

      kept = fn ->
        for table <- ~w(ehos_contract_removed_keys ehos_contract_view_records) do
          sql = "SELECT count(*) FROM #{table} WHERE view_table = 'TableCheckRooms'"
          Repo.query!(sql).rows |> List.flatten() |> hd()
        end
      end

      assert kept.() == [1, 1]
      assert migrate.(:up) == :ok
      assert kept.() == [0, 0]
      assert Repo.query!(~s|SELECT * FROM "TableCheckRooms"|).columns == ["room_id"]

      # Nothing is kept of a row that leaves after it.
      Repo.query!(~s|DELETE FROM "TableCheckRooms"|)
      assert kept.() == [0, 0]
      assert rooms_failure() =~ "column ehos_changed_at is missing"

      assert migrate.(:down) == :ok
      assert Testing.assert_read_model_tables([@rooms]) == :ok
    end

    @tag :tmp_dir
    test "a record on storage before version 9 is refused, saying what to run", %{tmp_dir: dir} do
      Repo.query!(~s|CREATE TABLE "TableCheckRooms" (room_id text PRIMARY KEY)|)
      Repo.query!("COMMENT ON TABLE ehos_contract_events IS '8'")
      [rooms] = EhosContract.ReadModelTable.of([@rooms])
      module = Module.concat([__MODULE__, RecordTooEarly])
      path = Path.join(dir, "20261229120001_record_changes_TableCheckRooms.exs")
      File.write!(path, EhosContract.ReadModelTable.record_migration(rooms, module))
      [{^module, _}] = Code.compile_file(path)

      assert_raise ArgumentError,
                   ~r/needs ehos_contract storage at version 9, and it is at version 8: call EhosContract\.Migrations\.up\(version: 9\) in a migration before this one/,
                   fn ->
                     Ecto.Migrator.up(Repo, 20_261_229_120_001, module,
                       log: false,
                       migration_lock: false
                     )
                   end
    end

    test "a migration creates a table only by its whole name, and only with create" do
      created_by? = &EhosContract.ReadModelTable.created_by?("visits", [&1])

      assert created_by?.("create table(:visits, primary_key: false) do")
      assert created_by?.("create table(:visits) do")
      assert created_by?.(~s|create table("visits", primary_key: false) do|)
      assert created_by?.("create_if_not_exists table(:visits) do")
      refute created_by?.("create table(:visits_archive, primary_key: false) do")
      refute created_by?.("alter table(:visits) do")
      refute created_by?.("drop table(:visits)")
    end

    @tag :tmp_dir
    test "gives a migration a version after every one the directory holds", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "99991231235959_far_ahead.exs"), "")

      Mix.Tasks.EhosContract.Gen.Migration.run([
        inspect(@contract),
        "visits",
        "--migrations-path",
        dir
      ])

      assert File.exists?(Path.join(dir, "99991231235960_create_#{@table}.exs"))
    end

    @tag :tmp_dir
    test "writes a migration that creates a table its contract fits", %{tmp_dir: dir} do
      Mix.Tasks.EhosContract.Gen.Migration.run([
        inspect(@contract),
        "visits",
        "--migrations-path",
        dir
      ])

      assert [path] = Path.wildcard(Path.join(dir, "*_create_#{@table}.exs"))
      source = File.read!(path)

      assert source =~ "create table(:#{@table}, primary_key: false) do"
      assert source =~ "add :visit_id, :text, primary_key: true"
      assert source =~ "add :paid, :bigint, null: false"
      assert source =~ "add :tags, {:array, :text}"
      assert source =~ "add :address, :map"
      # Personal, so an erasure may blank it, though the field is required.
      assert source =~ ~r/add :name, :text\n/
      assert source =~ "create index(:#{@table}, [:member_id])"
      assert source =~ "add :code_lists, {:array, {:array, :text}}"

      [{module, _}] = Code.compile_file(path)
      :ok = Ecto.Migrator.up(Repo, 20_261_028_000_000, module, log: false, migration_lock: false)

      assert Testing.assert_read_model_tables([@contract]) == :ok
    end

    @tag :tmp_dir
    test "never writes a second migration for a table, nor one for a read model without one",
         %{tmp_dir: dir} do
      args = [inspect(@contract), "visits", "--migrations-path", dir]
      Mix.Tasks.EhosContract.Gen.Migration.run(args)

      assert_raise Mix.Error, ~r/already holds a migration named create_#{@table}/, fn ->
        Mix.Tasks.EhosContract.Gen.Migration.run(args)
      end

      assert_raise Mix.Error, ~r/has no read model nowhere with a table/, fn ->
        Mix.Tasks.EhosContract.Gen.Migration.run([
          inspect(@contract),
          "nowhere",
          "--migrations-path",
          dir
        ])
      end
    end
  end
end
