defmodule Fulfilment.Tasks.Assignees do
  @moduledoc """
  **Invented.** Who may do a task, asked of EHOS two times:

  - `list/3`, for the form in which a lead chooses a person: first whether the signed-in
    person may give a task at all, which EHOS does not check, then the people of this
    application who may do that kind of task.
  - `supply/2`, on save, as the `EhosContract.Supplier` of `assignee_may_do_it`. The form
    can be old, and the browser can send another id, so the save does not trust the form.

  A person needs two capabilities to get a task: the one that the task is about, and
  `fulfilment.finish_task`, without which they could never say that it is done.

  An error of EHOS says that nobody could tell, and on save the caller gets a 503. It is not a
  "no".
  Some errors end by themselves, such as `:unavailable`. Others wait for a person, such as
  `:not_agreed`.

  One error of EHOS is an answer about the person: `:unknown_person`, for an id that names
  nobody. On save it is `false`, as for a person who may not do the task.

  **A capability that is granted for some records only.** The answer of EHOS does not say
  which records. The contract declares that a capability has a scope, such as
  `fulfilment.confirm_pick`, which a picker holds for some warehouses. Nobody gets a task
  about such a capability here, and EHOS is not asked: `list/3` answers
  `{:error, :scope_not_known}`, so that the form can say why, and `supply/2` answers `false`.
  """

  @behaviour EhosContract.Supplier

  alias EhosContract.{Actor, Model, Supplier}
  alias EhosContract.Auth.People
  alias EhosContract.Auth.People.Person
  alias Fulfilment.Contracts.{Orders, Tasks, Warehouse}

  # The capability that each kind of task needs, and the contract that declares it.
  @needs %{
    confirm_payment: {Orders, "fulfilment.confirm_payment"},
    confirm_pick: {Warehouse, "fulfilment.confirm_pick"}
  }

  # What each assignee needs beside it. The contract gives it no scope.
  @finish "fulfilment.finish_task"

  # `supply/2` runs in the transaction of the command, so a slow EHOS must not hold it. A page
  # waits no longer.
  @deadline 2_000

  @typedoc "Why nobody could tell. `supply/2` never gives `:unknown_person`: it answers `false`."
  @type reason :: People.reason()

  @doc """
  One page of the people whom `actor`, the signed-in person, can give a task of `kind`:
  those who may do it and finish it. `opts` are the `q:`, `limit:`, `after:` and `deadline:` of
  `EhosContract.Auth.People.list/1`. Give `after:` without `q:` and `limit:`: it carries
  those of the first page.

  `{:error, :may_not_give_tasks}` if `actor` may not give a task, and
  `{:error, :scope_not_known}` if the capability of `kind` has a scope. EHOS is then not asked.
  """
  @spec list(Actor.t(), atom(), keyword()) ::
          {:ok, %{people: [Person.t()], next: String.t() | nil}}
          | {:error, :may_not_give_tasks | :scope_not_known | reason()}
  def list(%Actor{} = actor, kind, opts \\ []) do
    {contract, capability} = Map.fetch!(@needs, kind)

    cond do
      "fulfilment.give_task" not in actor.capabilities ->
        {:error, :may_not_give_tasks}

      scoped?(contract, capability) ->
        {:error, :scope_not_known}

      true ->
        opts = Keyword.validate!(opts, [:q, :limit, :after, deadline: @deadline])
        People.directory().list([in: :application, capabilities: [capability, @finish]] ++ opts)
    end
  end

  @impl true
  @doc """
  Whether the assignee of a task may do it, asked at the save. The engine has already
  authorized the actor to give a task.
  """
  @spec supply(Actor.t(), Supplier.Request.t()) ::
          {:ok, %{assignee_may_do_it: boolean()}} | {:error, :not_supplied_here | reason()}
  def supply(_actor, %{contract: Tasks, name: :give_task, given: given}) do
    with {:ok, may?} <- may_do?(given.assignee_id, given.kind),
         do: {:ok, %{assignee_may_do_it: may?}}
  end

  def supply(_actor, _request), do: {:error, :not_supplied_here}

  defp may_do?(person, kind) do
    {contract, capability} = Map.fetch!(@needs, kind)

    if scoped?(contract, capability), do: {:ok, false}, else: check(person, capability)
  end

  defp check(person, capability) do
    asked = [people: [person], capabilities: [capability, @finish], deadline: @deadline]

    case People.directory().check(asked) do
      {:ok, %{^person => may?}} -> {:ok, may?}
      # About this person, since the call names no other.
      {:error, :unknown_person} -> {:ok, false}
      {:error, reason} -> {:error, reason}
    end
  end

  defp scoped?(contract, capability),
    do: Map.fetch!(Model.capabilities(contract), capability).scope != nil
end
