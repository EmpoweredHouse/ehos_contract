defmodule EhosContract.ActorTest do
  @moduledoc """
  What a credential's actor keeps of the call besides its subject: the client the
  credential was issued to, and who acts for the subject (#768).
  """

  use ExUnit.Case, async: true

  alias EhosContract.Actor

  test "a credential's actor keeps its client and who acts for its subject" do
    actor =
      Actor.credential("u-anna", ["clinic.record_payment"], %{},
        client_id: "assistant",
        act: %{"sub" => "assistant-3", "client_id" => "assistant"}
      )

    assert {actor.client_id, actor.act} ==
             {"assistant", %{"sub" => "assistant-3", "client_id" => "assistant"}}

    assert Actor.recorded(actor) == %{
             "client_id" => "assistant",
             "act" => %{"sub" => "assistant-3", "client_id" => "assistant"}
           }
  end

  test "neither changes the label, so a retry through another client is the same command" do
    through_pages = Actor.credential("u-anna", [], %{}, client_id: "clinic-pages")
    through_assistant = Actor.credential("u-anna", [], %{}, client_id: "assistant")

    assert Actor.label(through_pages) == "actor:u-anna"
    assert Actor.label(through_assistant) == "actor:u-anna"
  end

  test "an act keeps what names a party at each level, and drops the rest" do
    act = %{
      "sub" => "assistant-3",
      "iss" => "https://ehos.test",
      "act" => %{"sub" => "agent-9", "client_id" => "agent", "amr" => ["pwd"]}
    }

    assert Actor.credential("u-anna", [], %{}, act: act).act == %{
             "sub" => "assistant-3",
             "act" => %{"sub" => "agent-9", "client_id" => "agent"}
           }
  end

  test "an actor without a client records nothing of it" do
    for actor <- [
          Actor.credential("u-anna", []),
          Actor.system(:nightly_import),
          Actor.seed(:sample_data),
          Actor.reaction(:policy, :bill_visit)
        ] do
      assert {actor.client_id, actor.act, Actor.recorded(actor)} == {nil, nil, %{}}
    end
  end

  test "a malformed client or act raises, as a blank subject does" do
    for opts <- [
          [client_id: ""],
          [client_id: " "],
          [client_id: 7],
          [client_id: "assistant" <> <<0>>],
          [client_id: <<0xFF>>],
          [act: "assistant-3"],
          [act: %{"client_id" => "assistant"}],
          [act: %{"sub" => ""}],
          [act: %{"sub" => 3}],
          [act: %{"sub" => "assistant-3", "act" => "agent-9"}],
          [act: %{"sub" => "assistant-3", "client_id" => ""}],
          [act: chain(5)],
          [client_id: String.duplicate("a", 256)],
          [act: %{"sub" => String.duplicate("a", 256)}],
          [act: %{"sub" => "assistant-3", "client_id" => String.duplicate("a", 256)}],
          [clientid: "assistant"]
        ] do
      assert_raise ArgumentError, fn -> Actor.credential("u-anna", [], %{}, opts) end
    end

    # Control: four levels are kept, and a name of 255 bytes.
    assert Actor.credential("u-anna", [], %{}, act: chain(4)).act == chain(4)
    longest = String.duplicate("a", 255)
    assert Actor.credential("u-anna", [], %{}, client_id: longest).client_id == longest
  end

  test "a subject that no row could name raises" do
    for subject <- ["", " ", "u-anna" <> <<0>>, <<0xFF>>, String.duplicate("u", 256)] do
      assert_raise ArgumentError, fn -> Actor.credential(subject, []) end
    end

    # Control: a subject of 255 bytes is kept.
    longest = String.duplicate("u", 255)
    assert Actor.credential(longest, []).subject == longest
  end

  # An act `levels` deep: a party acting for the subject, another acting for that one, ...
  defp chain(1), do: %{"sub" => "p-1"}
  defp chain(levels), do: %{"sub" => "p-#{levels}", "act" => chain(levels - 1)}
end
