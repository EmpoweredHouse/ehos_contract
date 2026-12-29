defmodule EhosContract.BootTest do
  @moduledoc """
  `EhosContract` as a child of the host's supervision tree (plan E7a: the child
  becomes a supervisor). It scans the registry and records the deployment, so a host
  cannot remember one and forget the other; unless subscriptions are `:manual`, it
  registers every subscription and starts a runner for each.
  """

  use EhosContract.DataCase, async: false

  alias DispatchRig.Ledger
  alias DispatchRig.Ledger.Commands.{Deposit, OpenAccount}
  alias EhosContract.{Actor, Implementations, Model, SubscriptionRecord}

  @clerk Actor.credential("u-1", ["dispatch_rig.open_account", "dispatch_rig.deposit"])

  # The runners have a supervisor of their own, beside the inbox keepers.
  defp runners(supervisor) do
    for {EhosContract.Subscription.Runners, runners, :supervisor, _} <-
          Supervisor.which_children(supervisor),
        {{EhosContract.Subscription.Runner, key}, _pid, :worker, _} <-
          Supervisor.which_children(runners),
        do: key
  end

  test "the child is a supervisor" do
    assert %{id: EhosContract, start: {EhosContract, :start_link, [[]]}, type: :supervisor} =
             Supervisor.child_spec(EhosContract, [])
  end

  test "booting loads the registry and records the deployment; :manual starts no runner" do
    assert EhosContract.TestRepo.all(EhosContract.Deployment) == []

    supervisor = start_supervised!(EhosContract)

    refute EhosContract.Registry.contracts() == []
    refute EhosContract.TestRepo.all(EhosContract.Deployment) == []
    assert runners(supervisor) == []
    assert Repo.all(SubscriptionRecord) == []
  end

  test "a misspelled key of the configuration stops the boot, naming the key" do
    Application.put_env(:ehos_contract, :autorizer, EhosContract.Authorizer.Default)
    on_exit(fn -> Application.delete_env(:ehos_contract, :autorizer) end)

    assert {:error, {{%ArgumentError{message: message}, _}, _}} = start_supervised(EhosContract)
    assert message =~ ":autorizer"
  end

  # Plan DD, T2a (#240). DDL is transactional, so the sandbox rolls the version back.
  test "storage at an older version than the release needs stops the boot, saying what to run" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '1'")

    assert {:error, {{%ArgumentError{message: message}, _}, _}} = start_supervised(EhosContract)

    assert message =~
             "storage is at version 1, and this release needs version 9, since read model " <>
               ":shelf_list of ExportRig.Loans is marked for EHOS's reader: add a migration " <>
               "calling EhosContract.Migrations.up(version: 9)"

    assert EhosContract.TestRepo.all(EhosContract.Deployment) == [],
           "refused before anything is recorded"
  end

  # #808: version 9 adds only what the record of changes keeps, which only the export of a
  # marked read model reads and writes.
  test "storage at version 8 runs an application that marks no read model for EHOS's reader" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '8'")
    marked = EhosContract.Model.fetch(ExportRig.Loans)
    unmarked = %{marked | read_models: Enum.map(marked.read_models, &Map.delete(&1, :ei))}

    assert EhosContract.Migrations.check!(Repo, [unmarked]) == :ok
    assert EhosContract.Migrations.check!(Repo, []) == :ok

    assert_raise ArgumentError,
                 ~r/is at version 8, and this release needs version 9, since read model :shelf_list of ExportRig\.Loans is marked for EHOS's reader: add a migration calling EhosContract\.Migrations\.up\(version: 9\)/,
                 fn -> EhosContract.Migrations.check!(Repo, [unmarked, marked]) end

    # The boot asks for the contracts it runs, the rig's among them.
    assert {:error, {{%ArgumentError{message: message}, _}, _}} = start_supervised(EhosContract)
    assert message =~ "this release needs version 9, since read model :shelf_list"

    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '7'")

    assert_raise ArgumentError, ~r/is at version 7, and this release needs version 8: add/, fn ->
      EhosContract.Migrations.check!(Repo, [unmarked])
    end
  end

  defmodule BackToVersion8 do
    @moduledoc false
    use Ecto.Migration
    def up, do: EhosContract.Migrations.down(version: 9)
  end

  # Version 9 rolled back, its tables and functions gone, as in a database that a release
  # before it migrated: the engine boots there and writes, with no migration of the team's.
  test "an application that marks no read model runs on a database without version 9" do
    for %{table: table, key: key} <- EhosContract.ReadModelTable.of([ExportRig.Loans]) do
      {_record, unrecord} = EhosContract.ReadModelTable.recording(table, key)
      Enum.each(unrecord, &Repo.query!/1)
    end

    options = [log: false, migration_lock: false]
    :ok = Ecto.Migrator.up(Repo, 20_261_229_000_000, BackToVersion8, options)

    assert %{rows: [["8", nil]]} =
             Repo.query!(
               "SELECT obj_description('ehos_contract_events'::regclass), " <>
                 "to_regclass('ehos_contract_view_records')::text"
             )

    {:ok, modules} = :application.get_key(:ehos_contract, :modules)
    configured(Enum.filter(modules, &String.starts_with?(inspect(&1), "DispatchRig.")))
    assert start_supervised!(EhosContract)

    open = %OpenAccount{account_id: "acc-8", branch_id: "b-1"}
    assert {:ok, _} = EhosContract.dispatch(Ledger, open, actor: @clerk)
    deposit = %Deposit{account_id: "acc-8", amount: 5}
    assert {:ok, _} = EhosContract.dispatch(Ledger, deposit, actor: @clerk)
  end

  # The contracts an application configures, `modules` of the test material.
  defp configured(modules) do
    :application.unload(:boot_rig)

    :ok =
      :application.load(
        {:application, :boot_rig,
         [description: ~c"rig", vsn: ~c"0", modules: modules, registered: [], applications: []]}
      )

    previous = Application.fetch_env!(:ehos_contract, :applications)
    Application.put_env(:ehos_contract, :applications, [:boot_rig])

    on_exit(fn ->
      Application.put_env(:ehos_contract, :applications, previous)
      :application.unload(:boot_rig)
      EhosContract.Registry.load!()
    end)
  end

  test "storage missing stops the boot too, saying to migrate" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS NULL")
    assert {:error, {{%ArgumentError{message: none}, _}, _}} = start_supervised(EhosContract)
    assert none =~ "has no ehos_contract storage in its current schema"
  end

  # Plan DD, P2h (#221): V03 removes columns this release no longer writes, and a newer
  # version may remove one it does, so a node of an older release stops rather than
  # failing on every append. A deploy stops the old nodes before it migrates.
  test "storage a newer release migrated stops the boot, saying it is newer" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '10'")
    Repo.query!("COMMENT ON TABLE ehos_contract_commands IS '10'")

    assert {:error, {{%ArgumentError{message: message}, _}, _}} = start_supervised(EhosContract)

    assert message =~
             "storage is at version 10, newer than version 9, which this release of " <>
               "ehos_contract knows"

    assert EhosContract.TestRepo.all(EhosContract.Deployment) == [],
           "refused before anything is recorded"
  end

  # Issue #770: a newer version that only adds records an older release as the oldest
  # that runs on it, and that release starts, saying so.
  test "storage a newer release only added to lets the boot through, with a warning" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '10'")
    Repo.query!("COMMENT ON TABLE ehos_contract_commands IS '9'")

    log = ExUnit.CaptureLog.capture_log(fn -> assert start_supervised!(EhosContract) end)

    assert log =~
             "storage is at version 10, newer than version 9, which this release knows; it " <>
               "records that version 9 and later run on it, so this release starts"
  end

  test "storage of a newer version that records no oldest release stops the boot" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '10'")

    # No comment, and one a host wrote that is not a version: neither is trusted.
    for oldest <- ["NULL", "'the commands each call leaves'", "'0'", "'-1'"] do
      Repo.query!("COMMENT ON TABLE ehos_contract_commands IS #{oldest}")

      assert {:error, {{%ArgumentError{message: message}, _}, _}} =
               start_supervised(EhosContract)

      assert message =~ "storage is at version 10, newer than version 9"
    end
  end

  defmodule RollingBackRepo do
    @moduledoc false
    # The test repo, on which a rollback to version 7 commits just before the oldest
    # release is read, after the version was.
    alias EhosContract.TestRepo

    def query!(sql, params, opts) do
      if sql =~ "'ehos_contract_commands'" do
        TestRepo.query!("COMMENT ON TABLE ehos_contract_events IS '7'")
        TestRepo.query!("COMMENT ON TABLE ehos_contract_commands IS '7'")
      end

      TestRepo.query!(sql, params, opts)
    end
  end

  # A floor read beside another version than the first read gave is not paired with it:
  # version 10 with version 7's floor would start a release that neither state starts.
  test "storage rolled back while the engine starts stops the boot" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '10'")
    Repo.query!("COMMENT ON TABLE ehos_contract_commands IS '10'")

    assert_raise ArgumentError, ~r/storage is at version 10, newer than version 9/, fn ->
      EhosContract.Migrations.check!(RollingBackRepo, [])
    end
  end

  # Before 0.3.0 the versions ran to 5 with another meaning; a database that kept one
  # still has the column V03 removes, so it is not taken for this release's version 3.
  test "storage migrated before 0.3.0 stops the boot, saying it cannot be upgraded" do
    Repo.query!("ALTER TABLE ehos_contract_events ADD COLUMN instance_id text")

    assert {:error, {{%ArgumentError{message: message}, _}, _}} = start_supervised(EhosContract)
    assert message =~ "records version 9, and it was migrated before 0.3.0"
  end

  # Issue #774: a host or a data-catalog tool may describe the table in its comment.
  test "a version comment that is not a version stops the boot, naming the table" do
    for comment <- ["the events of every contract", "8 events", "0"] do
      Repo.query!("COMMENT ON TABLE ehos_contract_events IS '#{comment}'")

      assert {:error, {{%ArgumentError{message: message}, _}, _}} =
               start_supervised(EhosContract)

      assert message =~
               "the comment on table ehos_contract_events is #{inspect(comment)}, which is " <>
                 "not a version: ehos_contract records the version of its storage there"
    end
  end

  test "control: storage at the release's version lets the boot through" do
    Repo.query!("COMMENT ON TABLE ehos_contract_events IS '9'")
    assert start_supervised!(EhosContract)
  end

  defmodule UnreachableRepo do
    @moduledoc false
    def query!(_sql, _params, _opts),
      do: raise(DBConnection.ConnectionError, "too many connections")
  end

  test "a database the boot cannot ask fails as itself, never as storage to migrate" do
    assert_raise DBConnection.ConnectionError, "too many connections", fn ->
      EhosContract.Migrations.check!(UnreachableRepo, [])
    end
  end

  # Storage at version 10 that records no oldest release: the boot asks all three of
  # its queries, the version, the column of storage before 0.3.0 and the oldest release.
  defmodule NewerRepo do
    @moduledoc false
    def query!(sql, _params, opts) do
      send(self(), {:query_options, opts})

      cond do
        sql =~ "ehos_contract_commands" -> %{rows: [[nil, "10"]]}
        sql =~ "instance_id" -> %{rows: []}
        true -> %{rows: [["ehos_contract_events", "10"]]}
      end
    end
  end

  # Issue #774: not the repo's timeout, 15 seconds by default, which a boot would wait out.
  test "the boot bounds each query it asks the database" do
    assert_raise ArgumentError, ~r/storage is at version 10, newer than version 9/, fn ->
      EhosContract.Migrations.check!(NewerRepo, [])
    end

    for _query <- 1..3, do: assert_received({:query_options, [log: false, timeout: 5_000]})
    refute_received {:query_options, _opts}
  end

  defmodule Unforgetting do
    @moduledoc false
  end

  test "a read model that projects personal data and defines no forget/2 stops the boot" do
    # The index the boot reads, with one read model's module swapped for one without
    # forget/2 — as a host that forgot to write it would have it.
    apps = Enum.uniq(List.wrap(Application.get_env(:ehos_contract, :applications)))
    key = {Implementations, apps}
    index = Implementations.index(nil)
    on_exit(fn -> :persistent_term.put(key, index) end)

    consumers =
      Enum.map(index.consumers, fn
        %{key: "shredding_rig.members:read_model:members"} = consumer ->
          %{consumer | module: Unforgetting}

        consumer ->
          consumer
      end)

    :persistent_term.put(key, %{index | consumers: consumers})
    # The key this test rebuilt is the one the boot reads; otherwise it tests nothing.
    assert Implementations.index(nil).consumers == consumers

    assert {:error, {{%ArgumentError{message: message}, _}, _}} = start_supervised(EhosContract)
    assert message =~ "read model :members of ShreddingRig.Members project personal data"
  end

  # #671: the effects delivered :at_least_once and the timers wait in the queue
  # :events. The suite's Oban runs no queue (`testing: :manual`); these tests put in its
  # place one that runs what a host configured, and the suite's back after.
  describe "Oban's queues" do
    import ExUnit.CaptureLog

    defp with_oban(overrides, fun) do
      conf = Application.fetch_env!(:ehos_contract, Oban)
      :ok = Supervisor.stop(Oban.whereis(Oban))

      on_exit(fn ->
        {:ok, pid} = Oban.start_link(conf)
        Process.unlink(pid)
      end)

      start_supervised!(
        {Oban,
         Keyword.merge(conf, [testing: :disabled, plugins: false, peer: false] ++ overrides)}
      )

      fun.()
    end

    test "a host whose Oban runs no :events is warned once, with the queue to add" do
      assert Implementations.index(nil).effects != %{},
             "the suite declares an effect delivered :at_least_once, or this tests nothing"

      log =
        with_oban([queues: [default: 10]], fn ->
          capture_log(fn -> start_supervised!(EhosContract) end)
        end)

      assert log =~
               "Oban runs no queue :events (its queues: [:default]), so the jobs of " <>
                 "EhosContract.EffectJob and EhosContract.TimerJob wait in its table until a " <>
                 "node runs the queue: add it where the host configures Oban, queues: [events: 10]"

      assert [_, _] = String.split(log, "Oban runs no queue :events"), "warned once"
    end

    # `exclude:` narrows the registry's scan, not what dispatch enqueues: a contract it
    # leaves out still has its effects and timers run as jobs.
    test "a contract left out by exclude: still counts" do
      waiting =
        for contract <- EhosContract.Registry.contracts(),
            model = Model.fetch(contract),
            Enum.any?(model.effects, &(&1.delivery == :at_least_once)) or
              Enum.any?(model.process_managers, &(&1.timers != [])),
            do: contract |> Module.split() |> hd()

      Application.put_env(:ehos_contract, :exclude, Enum.uniq(waiting))

      on_exit(fn ->
        Application.delete_env(:ehos_contract, :exclude)
        EhosContract.Registry.load!()
      end)

      log =
        with_oban([queues: [default: 10]], fn ->
          capture_log(fn -> start_supervised!(EhosContract) end)
        end)

      assert log =~ "the jobs of EhosContract.EffectJob and EhosContract.TimerJob wait"
      # The exclusion took effect: no contract whose jobs wait is left in the scan.
      refute waiting == []
      scanned = Enum.map(EhosContract.Registry.contracts(), &hd(Module.split(&1)))
      assert MapSet.disjoint?(MapSet.new(waiting), MapSet.new(scanned))
    end

    test "control: a host whose Oban runs :events is not warned" do
      # Paused, so the queue is configured and runs no job of the shared database.
      log =
        with_oban([queues: [default: 10, events: [limit: 1, paused: true]]], fn ->
          capture_log(fn -> start_supervised!(EhosContract) end)
        end)

      refute log =~ ":events"
    end

    test "under Oban's testing modes, which run no queue by design, nothing is said" do
      # The suite's own Oban: `testing: :manual`, and its queues therefore none.
      assert Oban.config(Oban).queues == []
      refute capture_log(fn -> start_supervised!(EhosContract) end) =~ ":events"
    end
  end

  describe "without :manual" do
    setup do
      Application.put_env(:ehos_contract, :subscriptions, :run)
      on_exit(fn -> Application.put_env(:ehos_contract, :subscriptions, :manual) end)
    end

    # The runners are stopped with the test, possibly in the middle of a query, and the
    # pool logs the connection they held.
    @tag :capture_log
    test "registers every subscription, starts a runner for each, and they catch up" do
      {:ok, _} =
        EhosContract.dispatch(Ledger, %OpenAccount{account_id: "a-1", branch_id: "b-7"},
          actor: @clerk
        )

      {:ok, _} =
        EhosContract.dispatch(Ledger, %Deposit{account_id: "a-1", amount: 10}, actor: @clerk)

      supervisor = start_supervised!(EhosContract)

      keys = Enum.map(Implementations.subscribed(), & &1.key)
      assert Enum.sort(runners(supervisor)) == Enum.sort(keys)
      assert Enum.sort(Enum.map(Repo.all(SubscriptionRecord), & &1.name)) == Enum.sort(keys)

      # The ordered read model is fed by its runner, which polls: the sandbox never
      # commits, so no notification reaches it.
      assert eventually(fn ->
               Repo.all(from(l in "dispatch_rig_lines", select: l.amount)) == [10]
             end)
    end

    test "subscription_poll: reaches the node's poll, and anything else is refused" do
      supervisor = start_supervised!({EhosContract, subscription_poll: 5_000})

      [head] =
        for {EhosContract.Subscription.Head, pid, :worker, _} <-
              Supervisor.which_children(supervisor),
            do: pid

      assert :sys.get_state(head).poll == 5_000
      stop_supervised!(EhosContract)

      assert {:error, {{%ArgumentError{message: zero}, _}, _}} =
               start_supervised({EhosContract, subscription_poll: 0})

      assert zero =~ "subscription_poll: is a number of milliseconds from 1 to 4294967295, got: 0"

      assert {:error, {{%ArgumentError{message: too_long}, _}, _}} =
               start_supervised({EhosContract, subscription_poll: 4_294_967_296})

      assert too_long =~ "got: 4294967296"

      assert {:error, {{%ArgumentError{message: unknown}, _}, _}} =
               start_supervised({EhosContract, poll: 5_000})

      assert unknown =~ ":poll"
    end

    # #648: the suite's Oban runs its Postgres notifier under `public`, the schema of
    # the log, so the trigger wakes the runners and the engine sends no wake of its own.
    test "the boot finds that the log's trigger reaches the node" do
      start_supervised!(EhosContract)
      assert is_pid(Process.whereis(EhosContract.Subscription.Wake.name()))
    end

    test "a host with no subscription starts no runner and no poll" do
      apps = Enum.uniq(List.wrap(Application.get_env(:ehos_contract, :applications)))
      key = {Implementations, apps}
      index = Implementations.index(nil)
      on_exit(fn -> :persistent_term.put(key, index) end)
      :persistent_term.put(key, %{index | subscribed: []})

      supervisor = start_supervised!(EhosContract)

      assert for({id, _, _, _} <- Supervisor.which_children(supervisor), do: id) == []
      assert Process.whereis(EhosContract.Subscription.Runners) == nil
      assert Process.whereis(EhosContract.Subscription.Wake.name()) == nil
    end
  end

  defp eventually(check, tries \\ 30) do
    cond do
      check.() -> true
      tries == 0 -> false
      true -> Process.sleep(100) && eventually(check, tries - 1)
    end
  end
end
