defmodule Fulfilment.TasksTest do
  @moduledoc """
  A task given to a person: whom the form offers (`Fulfilment.Tasks.Assignees.list/3`), and
  what the save does with the person whom the form names. The people of the test stand in for
  EHOS (`EhosContract.Auth.Testing.stub_people/1`).

  | What the save meets | Answer |
  |---|---|
  | the caller may not give a task | 403, and EHOS is not asked |
  | the person may do it | 200 |
  | the person may not do it, or the id names nobody | 422, the business's refusal |
  | the capability is granted for some warehouses only | 422, and EHOS is not asked |
  | nobody can tell | 503, and nothing is written |
  """

  use EhosContractHost.DataCase, async: false
  use EhosContract.Auth.Testing

  import Phoenix.ConnTest
  import Plug.Conn

  alias EhosContract.{Actor, Event}
  alias EhosContract.Auth.People.Person
  alias EhosContract.Supplier.Request
  alias Fulfilment.Contracts.{Orders, Tasks}
  alias Fulfilment.Tasks.Assignees

  @endpoint EhosContractHostWeb.Endpoint

  @ada "6f1c0a1e-0000-4000-8000-000000000001"
  @bob "6f1c0a1e-0000-4000-8000-000000000002"
  @nobody "6f1c0a1e-0000-4000-8000-000000000009"

  @may_do ["fulfilment.confirm_payment", "fulfilment.confirm_pick", "fulfilment.finish_task"]
  @lead Actor.credential("lead-lu", ["fulfilment.give_task"])

  @task %{task_id: "task-1", order_id: "order-1", kind: "confirm_payment", assignee_id: @ada}

  setup do
    stub_people(people(ada: @may_do, bob: []))
  end

  describe "the form" do
    test "offers a lead only the people who may do the task" do
      assert {:ok, %{people: [%Person{id: @ada}], next: nil}} =
               Assignees.list(@lead, :confirm_payment)
    end

    test "does not offer a person who could never say that the task is done" do
      stub_people(people(ada: ["fulfilment.confirm_payment"], bob: @may_do))

      assert {:ok, %{people: [%Person{id: @bob}]}} = Assignees.list(@lead, :confirm_payment)

      assert answer(give(@task)) == {422, %{"rejected" => "given_to_who_may_do_it"}}
    end

    test "offers nobody to a person who may not give a task" do
      # EHOS would fail the call, and is not asked.
      stub_people({:error, :unavailable})

      assert Assignees.list(Actor.credential("desk-cy", @may_do), :confirm_payment) ==
               {:error, :may_not_give_tasks}
    end

    test "says that it cannot tell while EHOS does not answer, not that nobody may" do
      stub_people({:error, :unavailable})
      assert Assignees.list(@lead, :confirm_payment) == {:error, :unavailable}
    end

    test "offers nobody for a capability that is granted for some warehouses only" do
      assert Assignees.list(@lead, :confirm_pick) == {:error, :scope_not_known}
    end
  end

  describe "the save" do
    test "gives the task to a person who may do it" do
      assert give(@task).status == 200
      assert given() == [@ada]
    end

    test "refuses a person who may not do it" do
      assert answer(give(%{@task | assignee_id: @bob})) ==
               {422, %{"rejected" => "given_to_who_may_do_it"}}

      assert given() == []
    end

    test "refuses a person who lost the role after the form offered them" do
      assert {:ok, %{people: [%Person{id: offered}]}} = Assignees.list(@lead, :confirm_payment)
      stub_people(people(ada: [], bob: []))

      assert answer(give(%{@task | assignee_id: offered})) ==
               {422, %{"rejected" => "given_to_who_may_do_it"}}

      assert given() == []
    end

    test "refuses a caller who may not give a task before it asks EHOS" do
      stub_people({:error, :unavailable})

      assert answer(give(@task, credential("desk-cy", @may_do))) ==
               {403, %{"refused" => "missing_capability"}}
    end

    test "refuses a caller who answers in place of EHOS" do
      claimed = Map.merge(@task, %{assignee_id: @bob, assignee_may_do_it: true})

      assert answer(give(claimed)) == {422, %{"invalid" => %{"assignee_may_do_it" => "supplied"}}}
      assert given() == []
    end

    test "keeps the task as it was while EHOS does not answer, and gives it once EHOS does" do
      stub_people(people(ada: @may_do, bob: @may_do))
      assert give(@task).status == 200

      to_bob = %{@task | assignee_id: @bob}

      for reason <- [:unavailable, :rate_limited, :not_agreed, :unsupported] do
        stub_people({:error, reason})
        assert answer(give(to_bob)) == {503, %{"error" => "not_supplied"}}
        assert given() == [@ada]
      end

      stub_people(people(ada: @may_do, bob: @may_do))
      assert give(to_bob).status == 200
      assert given() == [@ada, @bob]
    end

    test "tells code that calls it why nobody could tell" do
      stub_people({:error, :not_agreed})

      assert EhosContract.call({:command, "fulfilment.give_task"}, string_keys(@task),
               actor: @lead
             ) ==
               {:error, {:not_supplied, :not_agreed}}
    end

    test "refuses an id that names nobody, since a second try gets the same answer" do
      for id <- [@nobody, "desk-ada"] do
        assert answer(give(%{@task | assignee_id: id})) ==
                 {422, %{"rejected" => "given_to_who_may_do_it"}}
      end

      assert given() == []
    end

    test "refuses a capability that is granted for some warehouses only, and does not ask EHOS" do
      # Ada holds it for some warehouse, which the answer of EHOS would not name.
      stub_people({:error, :unavailable})

      assert answer(give(%{@task | kind: "confirm_pick"})) ==
               {422, %{"rejected" => "given_to_who_may_do_it"}}

      assert given() == []
    end

    test "says of a request that is not about a task that it does not supply it" do
      request = %Request{
        kind: :command,
        capability: "fulfilment.confirm_payment",
        contract: Orders,
        name: :confirm_payment,
        fields: [:fee],
        given: %{}
      }

      assert Assignees.supply(@lead, request) == {:error, :not_supplied_here}
    end
  end

  test "the person it is given to finishes it, and nobody else" do
    assert give(@task).status == 200

    finish =
      &command(credential(&1, ["fulfilment.finish_task"]), "finish_task", %{task_id: "task-1"})

    assert answer(finish.(@bob)) == {422, %{"rejected" => "done_by_its_assignee"}}
    assert finish.(@ada).status == 200
  end

  test "an id in upper case names the same person" do
    assert give(%{@task | assignee_id: String.upcase(@ada)}).status == 200
    assert given() == [@ada]
  end

  test "each entry point refuses a credential without its capability" do
    assert assert_every_entry_refuses([Tasks], %{
             "fulfilment.give_task" => &give(@task, &1),
             "fulfilment.finish_task" => &command(&1, "finish_task", %{task_id: "task-1"})
           }) == :ok
  end

  defp people(ada: ada, bob: bob) do
    [
      %{id: @ada, email: "ada@example.com", name: "Ada", capabilities: ada},
      %{id: @bob, email: "bob@example.com", name: "Bob", capabilities: bob}
    ]
  end

  defp give(task, token \\ credential("lead-lu", ["fulfilment.give_task"])),
    do: command(token, "give_task", task)

  defp command(token, name, body) do
    build_conn()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_req_header("content-type", "application/json")
    |> post("/api/fulfilment/commands/fulfilment.#{name}", Jason.encode!(body))
  end

  defp answer(conn), do: {conn.status, Jason.decode!(conn.resp_body)}

  defp string_keys(map), do: Map.new(map, fn {key, value} -> {Atom.to_string(key), value} end)

  # Whom the log says task-1 was given to, first to last.
  defp given do
    Repo.all(
      from(e in Event,
        where: e.type == "fulfilment.tasks.given",
        order_by: e.position,
        select: e.payload["assignee_id"]
      )
    )
  end
end
