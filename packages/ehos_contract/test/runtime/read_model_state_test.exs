defmodule EhosContract.ReadModelStateTest do
  @moduledoc """
  What a read model holds, as `EhosContract.read_model_state/1` answers it (#808): the
  status of its subscription, its version against the code's, and the case of no row.
  An ordered read model is `rebuilding` until its replay reaches the head; an inline one
  added to a log that already holds its events is `stale`.
  """

  use EhosContract.DataCase, async: false

  @moduletag :capture_log

  alias DispatchRig.Ledger
  alias DispatchRig.Ledger.Commands.{Deposit, OpenAccount}
  alias EhosContract.{Actor, Event, Implementations, Subscription, SubscriptionRecord, Testing}

  @clerk Actor.credential("u-1", ["dispatch_rig.open_account", "dispatch_rig.deposit"])

  @lines "dispatch_rig.ledger:read_model:ledger_lines"
  @balances "dispatch_rig.ledger:read_model:balances"
  @movements "dispatch_rig.ledger:read_model:movements"

  defp dispatch(command), do: {:ok, _} = EhosContract.dispatch(Ledger, command, actor: @clerk)
  defp open, do: dispatch(%OpenAccount{account_id: "a-1", branch_id: "b-7"})
  defp deposit(amount), do: dispatch(%Deposit{account_id: "a-1", amount: amount})
  defp register(key), do: Subscription.register!(Repo, [Implementations.consumer(key)])
  defp row(key), do: Repo.get!(SubscriptionRecord, key)
  defp state(key), do: EhosContract.read_model_state(key)

  defp balances,
    do:
      Repo.all(
        from(b in "dispatch_rig_balances",
          order_by: b.account_id,
          select: {b.account_id, b.balance}
        )
      )

  defp set(key, changes),
    do: Repo.update_all(from(s in SubscriptionRecord, where: s.name == ^key), set: changes)

  # Runs `fun` once, when the next read of the log finds nothing: inside the transaction
  # of the step that finds the head, before the step ends.
  defp on_empty_read(fun) do
    id = "empty-read-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      Repo.config()[:telemetry_prefix] ++ [:query],
      fn _event, _measurements, metadata, _config ->
        with %{source: "ehos_contract_events", result: {:ok, %{num_rows: 0}}} <- metadata do
          :telemetry.detach(id)
          fun.()
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  describe "a read model delivered at least once" do
    test "with no row has read nothing, so it is rebuilding" do
      assert state(@lines) == :rebuilding
    end

    test "is rebuilding from its registration until its replay reaches the head, then ready" do
      open()
      deposit(10)
      register(@lines)

      assert %SubscriptionRecord{status: "rebuilding", position: 0} = row(@lines)
      assert state(@lines) == :rebuilding

      Testing.drain(only: @lines)
      assert %SubscriptionRecord{status: "running"} = row(@lines)
      assert state(@lines) == :ready

      # Past the head it stays ready: a new event is lag, not a replay.
      deposit(20)
      assert state(@lines) == :ready
    end

    test "is ready at the head its replay reached, though an event comes in after" do
      open()
      deposit(5)
      register(@lines)
      consumer = Implementations.consumer(@lines)
      assert {:applied, 1} = Subscription.step(Repo, consumer)
      assert %SubscriptionRecord{status: "rebuilding"} = row(@lines)

      # Under steady writes there is always one more: it is lag, not a replay.
      on_empty_read(fn -> deposit(10) end)
      Subscription.step(Repo, consumer)

      assert %SubscriptionRecord{status: "running"} = row(@lines)
      assert state(@lines) == :ready
    end

    test "is rebuilding still when a reset comes between the step and its end" do
      open()
      deposit(5)
      register(@lines)
      consumer = Implementations.consumer(@lines)
      assert {:applied, 1} = Subscription.step(Repo, consumer)
      assert %SubscriptionRecord{status: "rebuilding"} = row(@lines)

      on_empty_read(fn -> set(@lines, position: 0) end)
      Subscription.step(Repo, consumer)

      assert %SubscriptionRecord{status: "rebuilding", position: 0} = row(@lines)
      assert state(@lines) == :rebuilding
    end

    test "is rebuilding again after a reset, until the head" do
      open()
      deposit(10)
      Testing.drain(only: @lines)

      assert :ok = Subscription.rebuild(Repo, @lines)
      assert %SubscriptionRecord{status: "rebuilding", position: 0} = row(@lines)
      assert state(@lines) == :rebuilding

      Testing.drain(only: @lines)
      assert state(@lines) == :ready
    end
  end

  describe "a read model delivered in the transaction" do
    test "with no row is ready: dispatch projects it without one" do
      assert state(@balances) == :ready
    end

    test "registered over a log with none of its events runs, and is ready" do
      register(@balances)
      assert %SubscriptionRecord{status: "running"} = row(@balances)
      assert state(@balances) == :ready
    end

    test "registered over a log that holds its events is stale, until it is rebuilt" do
      open()
      register(@balances)

      assert %SubscriptionRecord{status: "stale"} = row(@balances)
      assert state(@balances) == :stale

      assert :ok = Subscription.rebuild(Repo, @balances)
      assert state(@balances) == :rebuilding

      Testing.drain(only: @balances)
      assert state(@balances) == :ready
    end

    test "registered over a log with only events of other types runs" do
      # Movements project deposits; the log holds only the account's opening.
      open()
      register(@movements)
      assert %SubscriptionRecord{status: "running"} = row(@movements)
      assert state(@movements) == :ready
    end
  end

  describe "a row another code version registered" do
    test "is not stepped by this node, unless it is stale" do
      open()
      Testing.drain(only: @lines)
      deposit(10)
      set(@lines, version: "another")

      # A node of another version rebuilt it: this one projects nothing into it.
      assert Subscription.step(Repo, Implementations.consumer(@lines)) == :idle

      assert row(@lines).position <
               List.last(Repo.all(from(e in Event, order_by: e.position))).position

      # Stale, it says it is not what any code declares, and every node takes events into it.
      set(@lines, status: "stale")
      assert {:applied, 1} = Subscription.step(Repo, Implementations.consumer(@lines))
    end

    test "delivered in the transaction is handed by dispatch to the runner, at its position" do
      open()
      Testing.drain(only: @balances)
      assert [{"a-1", 0}] = balances()
      at = row(@balances).position
      set(@balances, version: "another")

      # This node's dispatch projects nothing into the table of another version, and
      # hands it over, `rebuilding` from where that version left it.
      deposit(10)
      assert [{"a-1", 0}] = balances()
      assert %SubscriptionRecord{status: "rebuilding", position: ^at} = row(@balances)
      assert state(@balances) == :stale

      # A runner of that version takes it from there; here, after a restart that
      # registered it with this code, a rebuild would.
      set(@balances, version: Implementations.consumer(@balances).version)
      Testing.drain(only: @balances)
      assert [{"a-1", 10}] = balances()
      assert state(@balances) == :ready
    end

    test "an ordered read model's replay a deploy interrupts is stale, to be redone" do
      open()
      register(@lines)
      assert row(@lines).status == "rebuilding"

      set(@lines, version: "another")
      register(@lines)
      assert %SubscriptionRecord{status: "stale", version: "another"} = row(@lines)
    end

    test "an inline read model's replay a deploy interrupts is stale, to be redone" do
      open()
      register(@balances)
      set(@balances, status: "rebuilding", version: "another")

      register(@balances)
      assert %SubscriptionRecord{status: "stale", version: "another"} = row(@balances)
      assert state(@balances) == :stale
    end
  end

  describe "the first drain of a test" do
    test "registers a read model delivered in the transaction running: dispatch projected it" do
      open()
      deposit(10)
      Testing.drain(only: @balances)
      assert row(@balances).status == "running"
      assert state(@balances) == :ready
    end
  end

  describe "read in a transaction" do
    test "with lock: :key_share it reads the row, and a step of a runner still takes it" do
      open()
      Testing.drain(only: @lines)
      deposit(10)
      consumer = Implementations.consumer(@lines)

      assert {:ok, {:ready, %SubscriptionRecord{}}} =
               Repo.transaction(fn ->
                 state = Subscription.state(Repo, consumer, lock: :key_share)
                 # The same transaction: a step's FOR NO KEY UPDATE does not conflict.
                 assert {:applied, 1} = Subscription.step(Repo, consumer)
                 state
               end)
    end
  end

  describe "any read model" do
    test "is stale when its row has another version than this code's, whatever its status" do
      Testing.drain(only: [@lines, @balances])

      for key <- [@lines, @balances] do
        set(key, version: "another")
        assert row(key).status == "running"
        assert state(key) == :stale
      end
    end

    test "is stale or failing as its status says" do
      Testing.drain(only: @lines)

      set(@lines, status: "stale")
      assert state(@lines) == :stale

      set(@lines, status: "failing")
      assert state(@lines) == :failing
    end

    test "a key that names no read model is refused" do
      for key <- ["dispatch_rig.ledger:policy:flag_large_withdrawal", "nothing:read_model:x"] do
        assert_raise ArgumentError, ~r/names no read model of the configured applications/, fn ->
          state(key)
        end
      end
    end
  end
end
