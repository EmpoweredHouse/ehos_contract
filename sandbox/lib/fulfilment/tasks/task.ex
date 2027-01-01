defmodule Fulfilment.Tasks.Task do
  @moduledoc """
  **Invented.** Decides a task: given to a person who may do it, as the host says, given
  to another until it is done, and finished once by its assignee. Its status is the
  lifecycle's, which the engine computes from its events.
  """

  use Fulfilment.Contracts.Tasks, aggregate: :task

  @impl true
  def give_task(_command, %State{status: :done}), do: reject(:given_until_done)

  def give_task(%GiveTask{} = task, %State{} = state) do
    cond do
      # The host answered for the kind the request names, not for the kind the task has.
      state.kind != nil and {state.order_id, state.kind} != {task.order_id, task.kind} ->
        reject(:keeps_its_order_and_kind)

      not task.assignee_may_do_it ->
        reject(:given_to_who_may_do_it)

      true ->
        # EHOS takes an id in either case, and a credential names its person in lower case, which
        # `finish_task` compares.
        emit(%Given{
          task_id: task.task_id,
          order_id: task.order_id,
          kind: task.kind,
          assignee_id: String.downcase(task.assignee_id)
        })
    end
  end

  # The engine admits it for a task that is given, from its assignee alone, before this runs.
  @impl true
  def finish_task(%FinishTask{task_id: task}, _state), do: emit(%Done{task_id: task})

  @impl true
  def evolve(state, %Given{} = given),
    do: %{state | order_id: given.order_id, kind: given.kind, assignee_id: given.assignee_id}

  def evolve(state, %Done{}), do: state
end
