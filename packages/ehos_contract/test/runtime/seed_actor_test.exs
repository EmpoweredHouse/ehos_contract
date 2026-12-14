defmodule EhosContract.SeedActorTest do
  @moduledoc """
  The domain's seed actor (#683): the application's own code loading sample data, which
  no `by:` names. Dispatch permits it what a person of the domain may do and the domain's
  `not_seeded` does not name, in every scope and with no `Authorizer`; it refuses
  `:not_declared`, before the transaction and with no row, a declaration it may not use.
  In the seed run it also records an event its `records:` names (#793).

  It acts only in the seed run EHOS marks with `EHOS_SEED_RUN=true`, or, outside EHOS and
  outside a release, under Mix in `:dev` or `:test` where the configuration allows it (#793,
  #794). Elsewhere it is refused `:outside_seed_run`, with no row. The environment of the
  operating system is a mock here, so no test changes the process environment. Unless a test
  says otherwise, the process is one EHOS does not run, Mix runs it in `:dev`, and the
  configuration allows the seed, as on a developer's machine.

  On the invented `SeedRig.Shop`.
  """

  use EhosContract.DataCase, async: false

  alias EhosContract.{Actor, CommandRecord, Event, Receipt}
  alias EhosContract.SeedRun.EnvironmentMock
  alias SeedRig.Shop
  alias SeedRig.Shop.Commands.{ArchiveOrder, HandOver, PlaceOrder, RefundOrder, ReleaseOrder}
  alias SeedRig.Shop.Events.{GoodsReceived, NoteTaken, StockCounted}
  alias SeedRig.Shop.Queries.OrdersOfShop

  @issuer "https://ehos.example.com"

  setup do
    previous = Application.get_env(:ehos_contract, :allow_seed)
    allow_seed(true)
    on_exit(fn -> allow_seed(previous) end)
    environment(%{})
    :ok
  end

  defp seed, do: Actor.seed(:sample_data)

  defp allow_seed(nil), do: Application.delete_env(:ehos_contract, :allow_seed)
  defp allow_seed(allowed), do: Application.put_env(:ehos_contract, :allow_seed, allowed)

  # The variables of the operating system's environment that the engine reads, and Mix's
  # environment, :dev unless a test says otherwise.
  defp environment(variables, mix_env \\ :dev) do
    Hammox.stub(EnvironmentMock, :get, &Map.get(variables, &1))
    Hammox.stub(EnvironmentMock, :mix_env, fn -> mix_env end)
  end

  defp log, do: Repo.all(from(e in Event, order_by: e.position))
  defp rows, do: Repo.all(from(c in CommandRecord))

  defp place!(order, shop, opts \\ []) do
    {:ok, receipt} =
      EhosContract.dispatch(
        Shop,
        %PlaceOrder{order_id: order, shop_id: shop},
        [actor: seed()] ++ opts
      )

    receipt
  end

  test "the seed issues a command a person may issue, in any shop, with no Authorizer" do
    # A clerk's grant would narrow `place_order` to its shops; the seed's has none.
    place!("order-1", "shop-1")
    place!("order-2", "shop-9")

    assert {:ok, %Receipt{events: [_]}} =
             EhosContract.dispatch(Shop, %HandOver{order_id: "order-1", keeper_id: "manager-ada"},
               actor: seed()
             )

    assert Enum.map(log(), & &1.actor) == List.duplicate("system:sample_data", 3)
  end

  test "the seed records an event a person may record" do
    place!("order-1", "shop-1")

    assert {:ok, %Receipt{}} =
             EhosContract.record(Shop, %NoteTaken{order_id: "order-1"}, actor: seed())

    assert %{type: "seed_rig.shop.note_taken", actor: "system:sample_data"} = List.last(log())
  end

  describe "refused :not_declared, with no row" do
    setup do
      place!("order-1", "shop-1")

      {:ok, _} =
        EhosContract.dispatch(Shop, %HandOver{order_id: "order-1", keeper_id: "manager-ada"},
          actor: seed()
        )

      %{before: {length(log()), length(rows())}}
    end

    test "a command the domain's not_seeded names", %{before: before} do
      assert EhosContract.dispatch(Shop, %RefundOrder{order_id: "order-1"}, actor: seed()) ==
               {:error, :not_declared}

      assert {length(log()), length(rows())} == before
    end

    test "a command only a :system actor issues", %{before: before} do
      assert EhosContract.dispatch(Shop, %ArchiveOrder{order_id: "order-1"}, actor: seed()) ==
               {:error, :not_declared}

      assert {length(log()), length(rows())} == before
    end

    test "a command kept for the person its unit names, though nothing lists it", %{
      before: before
    } do
      assert EhosContract.dispatch(Shop, %ReleaseOrder{order_id: "order-1"}, actor: seed()) ==
               {:error, :not_declared}

      assert {length(log()), length(rows())} == before

      # Control: the :system actor passes that check, as it always has; here it is refused
      # only because the command does not name it.
      assert EhosContract.dispatch(Shop, %ReleaseOrder{order_id: "order-1"},
               actor: Actor.system(:nightly_job)
             ) == {:error, :not_declared}
    end

    test "an event only a :system actor records", %{before: before} do
      assert EhosContract.record(Shop, %StockCounted{order_id: "order-1"}, actor: seed()) ==
               {:error, :not_declared}

      assert {length(log()), length(rows())} == before
    end

    test "a query" do
      assert EhosContract.query(Shop, %OrdersOfShop{}, actor: seed()) == {:error, :not_declared}
    end
  end

  test "the seed is labelled as a :system actor of its name, and replays a step by its key" do
    assert Actor.label(seed()) == "system:sample_data"
    assert Actor.label(seed()) == Actor.label(Actor.system(:sample_data))

    # The replay matches a row on its key and label alone, so a row a :system actor of the
    # same name wrote before the kind changed is found as this one is: no second append.
    first = place!("order-1", "shop-1", idempotency_key: "seed:order-1")
    assert [%{issued_by: "system:sample_data", outcome: "accepted"}] = rows()

    again = place!("order-1", "shop-1", idempotency_key: "seed:order-1")
    assert again.positions == first.positions
    assert length(log()) == 1
  end

  test "a :system actor of the seed's name is no longer permitted once the kind is :seed" do
    assert EhosContract.dispatch(Shop, %PlaceOrder{order_id: "order-1", shop_id: "shop-1"},
             actor: Actor.system(:sample_data)
           ) == {:error, :not_declared}
  end

  describe "in the seed run" do
    setup do
      environment(%{"EHOS_ISSUER" => @issuer, "EHOS_SEED_RUN" => "true"})
      allow_seed(false)
      place!("order-1", "shop-1")
      :ok
    end

    test "it issues a command a person may, though the configuration does not allow the seed" do
      assert [%{actor: "system:sample_data"}] = log()
    end

    test "it records an event its records: names, which only a :system actor records" do
      assert {:ok, %Receipt{events: [_]}} =
               EhosContract.record(Shop, %GoodsReceived{order_id: "order-1"}, actor: seed())

      assert %{type: "seed_rig.shop.goods_received", actor: "system:sample_data"} =
               List.last(log())
    end

    test "it is refused :not_declared an event only a :system actor records that records: does not name" do
      before = {length(log()), length(rows())}

      assert EhosContract.record(Shop, %StockCounted{order_id: "order-1"}, actor: seed()) ==
               {:error, :not_declared}

      assert {length(log()), length(rows())} == before
    end

    test "a listed event it recorded as a :system actor of its name is not recorded again" do
      # The replay matches a row on its key and label alone, and the label is the one a
      # :system actor of the same name wrote before the kind changed to :seed.
      opts = [actor: seed(), idempotency_key: "seed:goods_received:order-1"]
      {:ok, first} = EhosContract.record(Shop, %GoodsReceived{order_id: "order-1"}, opts)

      assert [%{issued_by: "system:sample_data"}] =
               Enum.filter(rows(), &(&1.idempotency_key == "seed:goods_received:order-1"))

      {:ok, again} = EhosContract.record(Shop, %GoodsReceived{order_id: "order-1"}, opts)
      assert again.positions == first.positions
      assert length(log()) == 2
    end
  end

  describe "refused :outside_seed_run, with no row" do
    test "where EHOS does not run the process and the configuration does not allow the seed" do
      allow_seed(false)
      assert_refused()
    end

    test "where EHOS runs the process without the mark, though the configuration allows it" do
      environment(%{"EHOS_ISSUER" => @issuer})
      assert_refused()
    end

    test "where EHOS runs the process and the mark is false" do
      environment(%{"EHOS_ISSUER" => @issuer, "EHOS_SEED_RUN" => "false"})
      assert_refused()
    end

    test "where the mark is any value but true" do
      for value <- ["TRUE", "1", "yes", " true", ""] do
        environment(%{"EHOS_ISSUER" => @issuer, "EHOS_SEED_RUN" => value})
        assert_refused()
      end
    end

    test "where EHOS_AUDIENCE alone says EHOS runs the process, without the mark, though the configuration allows it" do
      environment(%{"EHOS_AUDIENCE" => "shop"})
      assert_refused()
    end

    test "in a release EHOS does not run, though the configuration allows it" do
      for variables <- [
            %{"RELEASE_NAME" => "shop"},
            %{"RELEASE_ROOT" => "/app"},
            %{"RELEASE_NAME" => "shop", "EHOS_SEED_RUN" => "true"}
          ] do
        environment(variables)
        assert_refused()
      end
    end

    test "where Mix runs the process in another environment than :dev or :test, or does not run it, though the configuration allows it" do
      for mix_env <- [:prod, :staging, nil] do
        environment(%{}, mix_env)
        assert_refused()
      end
    end

    test "where the mark is set but nothing says EHOS runs the process and the configuration does not allow the seed" do
      environment(%{"EHOS_SEED_RUN" => "true"})
      allow_seed(false)
      assert_refused()
    end
  end

  test "allowed in the seed run of a release EHOS runs, which EHOS_AUDIENCE alone marks" do
    environment(
      %{"EHOS_AUDIENCE" => "shop", "RELEASE_NAME" => "shop", "EHOS_SEED_RUN" => "true"},
      nil
    )

    allow_seed(false)

    place!("order-1", "shop-1")

    assert {:ok, %Receipt{}} =
             EhosContract.record(Shop, %GoodsReceived{order_id: "order-1"}, actor: seed())

    assert length(log()) == 2
  end

  test "allowed under Mix in :test where the configuration allows it, as in a suite" do
    environment(%{}, :test)

    place!("order-1", "shop-1")

    assert {:ok, %Receipt{}} =
             EhosContract.record(Shop, %GoodsReceived{order_id: "order-1"}, actor: seed())
  end

  test "allowed where only EHOS_ENVIRONMENT is set and the configuration allows it, as on a developer's machine" do
    environment(%{"EHOS_ENVIRONMENT" => "preview-42"})

    place!("order-1", "shop-1")

    assert {:ok, %Receipt{}} =
             EhosContract.record(Shop, %GoodsReceived{order_id: "order-1"}, actor: seed())

    assert length(log()) == 2
  end

  # A command, a recording a person may make and a recording its list names: each refused,
  # and nothing written.
  defp assert_refused do
    before = {length(log()), length(rows())}

    assert EhosContract.dispatch(Shop, %PlaceOrder{order_id: "order-9", shop_id: "shop-1"},
             actor: seed()
           ) == {:error, :outside_seed_run}

    assert EhosContract.record(Shop, %NoteTaken{order_id: "order-9"}, actor: seed()) ==
             {:error, :outside_seed_run}

    assert EhosContract.record(Shop, %GoodsReceived{order_id: "order-9"}, actor: seed()) ==
             {:error, :outside_seed_run}

    assert {length(log()), length(rows())} == before
  end
end
