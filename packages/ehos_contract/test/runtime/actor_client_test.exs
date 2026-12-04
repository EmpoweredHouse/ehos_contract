defmodule EhosContract.ActorClientTest do
  @moduledoc """
  Which client made a call, and who acted for its subject, as the log keeps them
  (#768): in the metadata of every event the call appends, and on the row each command
  leaves. An actor without a client writes neither, as no row before V08 has them.
  """

  use EhosContract.DataCase, async: false

  alias DispatchRig.Ledger
  alias DispatchRig.Ledger.Commands.{OpenAccount, Withdraw}
  alias DispatchRig.Ledger.Events.{BalanceConfirmed, InterestRecorded}
  alias EhosContract.{Actor, CommandRecord, Event, Rejection}

  @act %{"sub" => "assistant-3", "client_id" => "assistant"}

  defp through_assistant(capabilities),
    do: Actor.credential("u-anna", capabilities, %{}, client_id: "assistant", act: @act)

  defp last_event, do: Repo.one(from(e in Event, order_by: [desc: e.position], limit: 1))
  defp last_row, do: Repo.one(from(c in CommandRecord, order_by: [desc: c.recorded_at], limit: 1))

  test "a command's events and its row name the client and who acted" do
    assert {:ok, _} =
             EhosContract.dispatch(Ledger, %OpenAccount{account_id: "a-1", branch_id: "b-7"},
               actor: through_assistant(["dispatch_rig.open_account"])
             )

    event = last_event()
    assert event.actor == "actor:u-anna"

    assert event.metadata == %{
             "command" => "open_account",
             "issued_by" => "actor:u-anna",
             "client_id" => "assistant",
             "act" => @act
           }

    assert %{outcome: "accepted", issued_by: "actor:u-anna", client_id: "assistant", act: @act} =
             last_row()
  end

  test "a rejected command's row names them too" do
    actor = through_assistant(["dispatch_rig.open_account", "dispatch_rig.withdraw"])

    assert {:ok, _} =
             EhosContract.dispatch(Ledger, %OpenAccount{account_id: "a-1", branch_id: "b-7"},
               actor: actor
             )

    assert {:error, %Rejection{invariant: :balance_never_negative}} =
             EhosContract.dispatch(Ledger, %Withdraw{account_id: "a-1", amount: 150},
               actor: actor
             )

    assert %{outcome: "rejected", client_id: "assistant", act: @act} = last_row()
  end

  test "a call through the door from outside names them, as dispatch does" do
    assert {:ok, _} =
             EhosContract.call(
               {:command, "dispatch_rig.open_account"},
               %{"account_id" => "a-1", "branch_id" => "b-7"},
               actor: through_assistant(["dispatch_rig.open_account"])
             )

    assert %{"client_id" => "assistant", "act" => @act} = last_event().metadata
    assert %{client_id: "assistant", act: @act} = last_row()
  end

  test "a recorded event and its row name them" do
    assert {:ok, _} =
             EhosContract.record(Ledger, %BalanceConfirmed{account_id: "a-1"},
               actor: through_assistant(["dispatch_rig.balance_confirmed"])
             )

    assert %{"client_id" => "assistant", "act" => @act} = last_event().metadata
    assert %{type: "record:balance_confirmed", client_id: "assistant", act: @act} = last_row()
  end

  test "a credential that names only its client writes only the client" do
    actor = Actor.credential("u-anna", ["dispatch_rig.open_account"], %{}, client_id: "ehosctl")

    assert {:ok, _} =
             EhosContract.dispatch(Ledger, %OpenAccount{account_id: "a-1", branch_id: "b-7"},
               actor: actor
             )

    assert last_event().metadata == %{
             "command" => "open_account",
             "issued_by" => "actor:u-anna",
             "client_id" => "ehosctl"
           }

    assert %{client_id: "ehosctl", act: nil} = last_row()
  end

  test "an actor without a client writes no key and NULL" do
    assert {:ok, _} =
             EhosContract.dispatch(Ledger, %OpenAccount{account_id: "a-1", branch_id: "b-7"},
               actor: Actor.credential("u-anna", ["dispatch_rig.open_account"])
             )

    assert last_event().metadata == %{"command" => "open_account", "issued_by" => "actor:u-anna"}
    assert %{client_id: nil, act: nil} = last_row()

    assert {:ok, _} =
             EhosContract.record(Ledger, %InterestRecorded{account_id: "a-1", amount: 5},
               actor: Actor.system(:nightly_import)
             )

    refute Map.has_key?(last_event().metadata, "client_id")
    refute Map.has_key?(last_event().metadata, "act")
    assert %{issued_by: "system:nightly_import", client_id: nil, act: nil} = last_row()
  end

  test "the event an erasure appends names them" do
    officer = Actor.credential("u-officer", [], %{}, client_id: "console")

    assert {:ok, _} = EhosContract.erase(:member, "member-anna", actor: officer)

    assert last_event().metadata == %{"issued_by" => "actor:u-officer", "client_id" => "console"}
  end
end
