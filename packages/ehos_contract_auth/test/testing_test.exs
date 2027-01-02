defmodule EhosContract.Auth.TestingTest do
  @moduledoc """
  `EhosContract.Auth.Testing.assert_every_entry_refuses/3` asks a door for every
  capability a person may hold, and none for `<name>.subscribe` (plan E12c), which is
  the application's.
  """

  use ExUnit.Case, async: true

  defmodule Domain do
    @moduledoc false
    use EhosContract.Domain, name: :testing_rig, language: :en

    subdomain(:core, "Core", type: :core)
    context(:stock, "Stock", subdomain: :core)

    actor(:scheduler, :system, "Scheduler")
  end

  defmodule Stock do
    @moduledoc false
    use EhosContract.Contract, domain: Domain, context: :stock, id: "testing_rig.stock"

    subscribe {:other_shop, :order_placed, 1}, as: :order_placed do
      field(:order_id, :id)
    end

    aggregate :reservation, "Reservation" do
      identity(:order_id)
      command(:reserve, "Reserve", by: :scheduler, emits: :reserved)
      event(:reserved, "Reserved")
    end

    policy(:reserve_for_order, "Reserve for an order", handles: :order_placed, issues: :reserve)
  end

  test "a contract that consumes another application's event needs no door for it" do
    assert Map.keys(EhosContract.Model.capabilities(Stock)) == [
             "other_shop.order_placed.subscribe"
           ]

    assert EhosContract.Auth.Testing.assert_every_entry_refuses(Stock, %{}) == :ok
  end

  test "and a door named for it is one the contracts do not declare" do
    error =
      assert_raise ExUnit.AssertionError, fn ->
        EhosContract.Auth.Testing.assert_every_entry_refuses(Stock, %{
          "other_shop.order_placed.subscribe" => fn _token -> :ok end
        })
      end

    assert error.message =~ "not declared: other_shop.order_placed.subscribe"
  end
end

defmodule EhosContract.Auth.TestingSignInTest do
  @moduledoc """
  `EhosContract.Auth.Testing.sign_in/3` and `sign_out/1` (#443): a browser signed in
  without EHOS, which `EhosContract.Auth.Session` lets through as it does one signed in
  through EHOS, and signed out again.

  Not async: the key process reads and writes the table outside the test process.
  """

  use EhosContract.Auth.KeyCase, async: false

  import Plug.Test

  alias EhosContract.Actor
  alias EhosContract.Auth.{Session, SignIn, Testing}

  setup do
    keys = start_keys(ehos({:keys, [key_pair()]}))
    %{keys: keys, sign_in: :"sign_in_#{System.unique_integer([:positive])}"}
  end

  test "a browser signed in passes the session plug, with the actor of its credential",
       context do
    token = Testing.sign_in("u-anna", ["clinic.record_payment"], opts(context))

    conn = page(context, token)

    refute conn.halted
    assert %{subject: "u-anna"} = conn.assigns.ehos_contract_session

    assert %Actor{kind: :credential, subject: "u-anna", capabilities: capabilities} =
             conn.assigns.ehos_contract_actor

    assert MapSet.member?(capabilities, "clinic.record_payment")

    assert {:ok, %Actor{subject: "u-anna"}} =
             Session.actor(%{Session.session_key() => token}, opts(context))
  end

  test "a credential names the client and who acts when asked, and nothing of them otherwise",
       %{keys: keys} do
    act = %{"sub" => "assistant-3"}

    token =
      Testing.credential("u-anna", ["clinic.record_payment"], %{},
        keys: keys,
        client_id: "assistant",
        act: act
      )

    assert {:ok, %Actor{client_id: "assistant", act: ^act}} =
             EhosContract.Auth.verify(token, keys: keys)

    plain = Testing.credential("u-anna", ["clinic.record_payment"], %{}, keys: keys)
    assert {:ok, %Actor{client_id: nil, act: nil}} = EhosContract.Auth.verify(plain, keys: keys)
  end

  # #808: the credential EHOS's reader presents, as EHOS issues it.
  test "a recipient's credential holds the export alone, scoped to its views", %{keys: keys} do
    token = Testing.recipient_credential(["clinic_payments"], keys: keys)

    assert {:ok, %Actor{} = actor} = EhosContract.Auth.verify(token, keys: keys)
    assert actor.subject == "recipient-1"
    assert actor.capabilities == MapSet.new(["ehos_export"])
    assert actor.scopes == %{"ehos_export" => %{"view" => ["clinic_payments"]}}
    assert "recipient:" <> _uuid = actor.client_id
    assert actor.act == %{"sub" => "ei"}

    other = Testing.recipient_credential(["a", "b"], keys: keys, subject: "recipient-2")
    assert {:ok, %Actor{subject: "recipient-2"}} = EhosContract.Auth.verify(other, keys: keys)
  end

  test "signed out, the page sends a navigation to sign in and refuses anything else",
       context do
    token = Testing.sign_in("u-anna", [], opts(context))

    assert Testing.sign_out(token) == :ok
    assert Testing.sign_out(token) == :ok

    assert page(context, token).status == 401

    navigation = page(context, token, [{"accept", "text/html"}])
    assert navigation.status == 302

    assert {:error, :signed_out} =
             Session.actor(%{Session.session_key() => token}, opts(context))
  end

  test "the stand-in is started once, and a second browser shares it", context do
    first = Testing.sign_in("u-anna", [], opts(context))
    config = SignIn.config(context.sign_in)
    second = Testing.sign_in("u-bob", [], opts(context))

    assert SignIn.config(context.sign_in) == config
    assert first != second
    assert page(context, second).assigns.ehos_contract_session.subject == "u-bob"
  end

  test "browsers signed in at once, while the stand-in starts, all find it", context do
    tokens =
      1..20
      |> Enum.map(fn i ->
        Task.async(fn -> Testing.sign_in("u-#{i}", [], opts(context)) end)
      end)
      |> Task.await_many()

    assert length(Enum.uniq(tokens)) == 20
  end

  test "asked to refresh, the stand-in answers that EHOS is unavailable, and keeps its sessions",
       context do
    token = Testing.sign_in("u-anna", [], opts(context))

    assert SignIn.refresh(context.sign_in) == {:error, :ehos_unavailable}
    assert page(context, token).assigns.ehos_contract_session.subject == "u-anna"
  end

  test "past the credential's ten minutes, the stand-in cannot renew it", context do
    token = Testing.sign_in("u-anna", [], opts(context))
    later = DateTime.add(EhosContract.Clock.now(), 11 * 60)

    assert {:error, :ehos_unavailable} =
             EhosContract.Clock.at(later, fn ->
               Session.actor(%{Session.session_key() => token}, opts(context))
             end)

    # Where the development mode has not started, its signer renews nothing and no key is made.
    refute EhosContract.Auth.Development.started?(context.sign_in)
    assert :ets.whereis(EhosContract.Auth.Development) == :undefined
  end

  defp opts(context), do: [sign_in: context.sign_in, keys: context.keys]

  defp page(context, token, headers \\ []) do
    conn =
      Enum.reduce(headers, conn(:get, "/visits/7"), fn {key, value}, conn ->
        Plug.Conn.put_req_header(conn, key, value)
      end)

    conn
    |> init_test_session(%{Session.session_key() => token})
    |> Session.call(
      Session.init(sign_in: context.sign_in, keys: context.keys, assign_actor: true)
    )
  end
end

defmodule EhosContract.Auth.TestingBrowserTest do
  @moduledoc """
  `EhosContract.Auth.Testing.assert_every_entry_refuses/3` drives a page signed in through
  EHOS (#815): an entry `{:browser, fn browser_token -> … end}` gets a browser `sign_in/3`
  signed in without the capability, and a capability may take a list of entries, each with
  a subject of its own. The page is `EhosContract.Auth.TestHost.VisitLive`, which issues
  the command with the actor `EhosContract.Auth.Session.actor/2` gives it.

  Not async: the key process reads and writes the table outside the test process.
  """

  use EhosContract.Auth.KeyCase, async: false

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  alias EhosContract.Auth.{Session, Testing}

  @endpoint EhosContract.Auth.TestHost.Endpoint

  defmodule Clinic do
    @moduledoc false
    use EhosContract.Domain, name: :clinic, language: :en

    subdomain(:care, "Care", type: :core)
    context(:visits, "Visits", subdomain: :care)
    actor(:receptionist, :human, "Receptionist")
  end

  defmodule VisitSettlement do
    @moduledoc false
    use EhosContract.Contract, domain: Clinic, context: :visits, id: "clinic.visit_settlement"

    aggregate :visit, "Visit" do
      identity(:visit_id)
      command(:record_payment, "Record a payment", by: :receptionist, emits: :payment_recorded)
      command(:hand_over_visit, "Hand over a visit", by: :receptionist, emits: :visit_handed_over)
      event(:payment_recorded, "Payment recorded")
      event(:visit_handed_over, "Visit handed over")
    end
  end

  setup do
    keys = start_keys(ehos({:keys, [key_pair()]}))
    %{keys: keys, sign_in: :"sign_in_#{System.unique_integer([:positive])}"}
  end

  test "a page that issues the command with the session's actor passes", context do
    assert Testing.assert_every_entry_refuses(
             VisitSettlement,
             %{
               "clinic.record_payment" => {:browser, &record_payment(context, &1, "/visits/7")},
               "clinic.hand_over_visit" => &hand_over(context, &1)
             },
             opts(context)
           ) == :ok
  end

  test "a page that never asks fails, naming what stops a browser's event", context do
    error =
      assert_raise ExUnit.AssertionError, fn ->
        Testing.assert_every_entry_refuses(
          VisitSettlement,
          %{
            "clinic.record_payment" =>
              {:browser, &record_payment(context, &1, "/visits/7/silent")},
            "clinic.hand_over_visit" => &hand_over(context, &1)
          },
          opts(context)
        )
      end

    assert error.message =~ "the browser entry for clinic.record_payment"
    assert error.message =~ "redirect"
    assert error.message =~ "render_hook/3"
    assert error.message =~ "changeset"
  end

  test "a bearer entry that never asks fails with the bearer door's causes", context do
    error =
      assert_raise ExUnit.AssertionError, fn ->
        Testing.assert_every_entry_refuses(
          VisitSettlement,
          %{
            "clinic.record_payment" => fn _token -> :ok end,
            "clinic.hand_over_visit" => &hand_over(context, &1)
          },
          opts(context)
        )
      end

    assert error.message =~ "the entry point for clinic.record_payment"
    refute error.message =~ "render_hook/3"
  end

  test "a list checks each of its entries, each with a subject of its own", context do
    test = self()

    bearer = fn token ->
      {:ok, actor} = EhosContract.Auth.verify(token, keys: context.keys)
      send(test, {:called, :bearer, actor.subject})
      issue(actor, "clinic.record_payment")
    end

    browser = fn browser_token ->
      {:ok, actor} = Session.actor(%{Session.session_key() => browser_token}, session(context))
      send(test, {:called, :browser, actor.subject})
      record_payment(context, browser_token, "/visits/7")
    end

    assert Testing.assert_every_entry_refuses(
             VisitSettlement,
             %{
               "clinic.record_payment" => [bearer, {:browser, browser}],
               "clinic.hand_over_visit" => &hand_over(context, &1)
             },
             opts(context)
           ) == :ok

    assert_received {:called, :bearer, bearer_subject}
    assert_received {:called, :browser, browser_subject}
    assert bearer_subject != browser_subject

    # And an entry of the list that does not refuse fails the check.
    assert_raise ExUnit.AssertionError, ~r/browser entry for clinic.record_payment/, fn ->
      Testing.assert_every_entry_refuses(
        VisitSettlement,
        %{
          "clinic.record_payment" => [
            bearer,
            {:browser, &record_payment(context, &1, "/visits/7/silent")}
          ],
          "clinic.hand_over_visit" => &hand_over(context, &1)
        },
        opts(context)
      )
    end
  end

  test "a page whose mount asks for the capability, twice under live/2, passes", context do
    assert Testing.assert_every_entry_refuses(
             VisitSettlement,
             %{
               "clinic.record_payment" =>
                 {:browser, &record_payment(context, &1, "/visits/7/guarded")},
               "clinic.hand_over_visit" => &hand_over(context, &1)
             },
             opts(context)
           ) == :ok
  end

  test "scopes reach the bearer credential and the browser's", context do
    scopes = %{"clinic.hand_over_visit" => %{"clinic_id" => ["north"]}}
    test = self()

    browser = fn browser_token ->
      {:ok, actor} = Session.actor(%{Session.session_key() => browser_token}, session(context))
      send(test, {:scopes, :browser, actor.scopes})
      record_payment(context, browser_token, "/visits/7")
    end

    bearer = fn token ->
      {:ok, actor} = EhosContract.Auth.verify(token, keys: context.keys)
      send(test, {:scopes, :bearer, actor.scopes})
      issue(actor, "clinic.record_payment")
    end

    assert Testing.assert_every_entry_refuses(
             VisitSettlement,
             %{
               "clinic.record_payment" => [bearer, {:browser, browser}],
               "clinic.hand_over_visit" => &hand_over(context, &1)
             },
             opts(context) ++ [scopes: scopes]
           ) == :ok

    assert_received {:scopes, :bearer, ^scopes}
    assert_received {:scopes, :browser, ^scopes}
  end

  test "an option it does not take, and an entry of another shape, raise", context do
    assert_raise ArgumentError, ~r/unknown keys \[:sign_on\]/, fn ->
      Testing.assert_every_entry_refuses(VisitSettlement, %{}, sign_on: context.sign_in)
    end

    for entry <- [{:bearer, fn _token -> :ok end}, [], :page] do
      assert_raise ArgumentError, ~r/clinic.record_payment/, fn ->
        Testing.assert_every_entry_refuses(
          VisitSettlement,
          %{
            "clinic.record_payment" => entry,
            "clinic.hand_over_visit" => &hand_over(context, &1)
          },
          opts(context)
        )
      end
    end
  end

  defp opts(context), do: [keys: context.keys, sign_in: context.sign_in]
  defp session(context), do: [sign_in: context.sign_in, keys: context.keys]

  # The page's entry: the browser signed in, the page opened, and its event sent whether
  # the page offers the button or not, as a person without the capability could.
  defp record_payment(context, browser_token, path) do
    {:ok, view, _html} =
      build_conn()
      |> Plug.Test.init_test_session(%{
        Session.session_key() => browser_token,
        "test_host" => %{session: session(context), contracts: [VisitSettlement]}
      })
      |> live(path)

    render_hook(view, "record_payment", %{})
  end

  # A bearer door without HTTP: the credential verified, and the command issued with it.
  defp hand_over(context, token) do
    {:ok, actor} = EhosContract.Auth.verify(token, keys: context.keys)
    issue(actor, "clinic.hand_over_visit")
  end

  defp issue(actor, capability) do
    EhosContract.call({:command, capability}, %{"visit_id" => "visit-7"},
      actor: actor,
      contracts: [VisitSettlement]
    )
  end
end
