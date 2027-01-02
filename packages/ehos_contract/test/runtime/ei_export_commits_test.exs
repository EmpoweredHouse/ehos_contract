defmodule EhosContract.EiExportCommitsTest do
  @moduledoc """
  A page of the export against a rebuild, on real commits (#808): a page never reads a
  table a rebuild has emptied and still calls the read model `running`, which would
  make EHOS's reader take an empty last page for a read model with no rows.

  The page holds the read model's subscription row `FOR KEY SHARE` from the moment it
  reads its state until it has read its rows; `rebuild/2` takes the row `FOR UPDATE`
  before `reset/0`. Each test holds one side open in the test process and shows that
  the other waits. The sandbox cannot show it: its one connection serialises
  everything. So this runs on `EhosContract.CommitRepo`, with `:repo` pointed at it.
  """

  use ExUnit.Case, async: false

  @moduletag :capture_log

  import Ecto.Query

  alias EhosContract.CommitRepo, as: Repo
  alias EhosContract.{Actor, Implementations, Subscription, SubscriptionRecord}

  @shelf "export_rig.loans:read_model:shelf_list"
  @reader Actor.credential("recipient-1", ["ehos_export"], %{
            "ehos_export" => %{"view" => ["export_rig_shelf_list"]}
          })

  setup do
    previous = Application.fetch_env!(:ehos_contract, :repo)
    Application.put_env(:ehos_contract, :repo, Repo)
    on_exit(fn -> Application.put_env(:ehos_contract, :repo, previous) end)

    Repo.delete_all(from(s in SubscriptionRecord, where: s.name == @shelf))
    Repo.delete_all("export_rig_shelf_list")

    rows =
      for i <- 1..3,
          do: %{shelf: 1, loan_id: "loan-#{i}", borrower_id: "b-#{i}", name: "Name #{i}"}

    Repo.insert_all("export_rig_shelf_list", rows)

    consumer = Implementations.consumer(@shelf)
    Subscription.register!(Repo, [consumer])

    Repo.update_all(from(s in SubscriptionRecord, where: s.name == @shelf),
      set: [status: "running", version: consumer.version]
    )

    on_exit(fn ->
      Repo.delete_all(from(s in SubscriptionRecord, where: s.name == @shelf))
      Repo.delete_all("export_rig_shelf_list")
    end)

    %{consumer: consumer}
  end

  defp page(input \\ %{}),
    do:
      EhosContract.call(
        {:query, "ehos_export"},
        Map.put(input, "view", "export_rig_shelf_list"),
        actor: @reader
      )

  test "a rebuild waits for a page that has read the state, so the page reads every row",
       %{consumer: consumer} do
    {:ok, :done} =
      Repo.transaction(fn ->
        assert {:ready, _row} = Subscription.state(Repo, consumer, lock: :key_share)

        rebuild = Task.async(fn -> Subscription.rebuild(Repo, @shelf) end)
        assert Task.yield(rebuild, 300) == nil

        assert Repo.aggregate("export_rig_shelf_list", :count) == 3
        send(self(), {:rebuild, rebuild})
        :done
      end)

    assert_received {:rebuild, rebuild}
    assert Task.await(rebuild) == :ok
    assert page() == {:error, {:not_ready, :rebuilding}}
  end

  # A later page: the first page of a read also waits while a transaction writes to the
  # table, which `reset/0` does, so only a later one shows the wait for the row.
  test "a page waits for a rebuild that has emptied the table, and answers not ready",
       %{consumer: consumer} do
    {:ok, %{next: next}} = page(%{"limit" => "1"})

    {:ok, :done} =
      Repo.transaction(fn ->
        row =
          Repo.one(from(s in SubscriptionRecord, where: s.name == @shelf, lock: "FOR UPDATE"))

        :ok = consumer.module.reset()
        Repo.update!(SubscriptionRecord.changeset(row, %{status: "rebuilding", position: 0}))

        reading = Task.async(fn -> page(%{"cursor" => next}) end)
        assert Task.yield(reading, 300) == nil
        send(self(), {:page, reading})
        :done
      end)

    assert_received {:page, reading}
    assert Task.await(reading) == {:error, {:not_ready, :rebuilding}}
  end

  test "a page that cannot have the row in time gives way, and answers busy" do
    {:ok, :done} =
      Repo.transaction(fn ->
        Repo.one(from(s in SubscriptionRecord, where: s.name == @shelf, lock: "FOR UPDATE"))

        assert Task.await(Task.async(&page/0), 5_000) == {:error, {:not_ready, :busy}}
        :done
      end)

    assert {:ok, %{rows: [_, _, _]}} = page()
  end
end
