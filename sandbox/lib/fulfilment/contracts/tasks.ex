defmodule Fulfilment.Contracts.Tasks do
  @moduledoc """
  **Invented.** Tasks: the lead of the order desk gives a person one thing to do about an
  order, and that person says when it is done.

  - **Only a person who may do the task gets it.** The host says whether the assignee may
    (`supplied_by: :host`), so the question is asked again on each save through
    `EhosContract.call/3` or over HTTP: from the form, a program or an assistant. A caller
    who sends the answer is refused. Code that uses `EhosContract.dispatch/3` gives
    `supply: true`, or the host is not asked.
  - **A "no" and "nobody could tell" are different.** A "no" is the rule
    `given_to_who_may_do_it`. When the host cannot tell, the command is not decided, and
    the task stays as it was.
  - **A kind whose capability has a scope is never given**, such as `:confirm_pick`. The
    host cannot tell for which records a person holds the capability, so it
    answers `false`, whoever the assignee is, and the task is refused.
  - **A task keeps its kind.** The host is asked about the kind that the request names, so
    a request that names another kind than the task has is refused.
  """

  use EhosContract.Contract,
    domain: Fulfilment.Domain,
    context: :tasks,
    id: "fulfilment.tasks"

  aggregate :task, "Task" do
    identity :task_id

    state do
      field :order_id, {:id, :order}, optional: true
      field :kind, :task_kind, optional: true
      field :assignee_id, :id, optional: true
    end

    lifecycle do
      status :given, "Given"
      status :done, "Done", final: true

      initial :given, on: :given
      transition :given, :given, :given
      transition :given, :done, :done
    end

    invariant :given_to_who_may_do_it, "A task is given to a person who may do it"
    invariant :keeps_its_order_and_kind, "A task given again keeps its order and its kind"
    invariant :given_until_done, "A task is given to another person until it is done"
    invariant :done_by_its_assignee, "A task is done by the person it is given to"
    invariant :done_once_when_given, "A task that is given is done once"

    command :give_task, "Give a person a task",
      by: :desk_lead,
      emits: :given,
      rejects: [:given_to_who_may_do_it, :keeps_its_order_and_kind, :given_until_done] do
      field :order_id, {:id, :order}
      field :kind, :task_kind
      field :assignee_id, :id
      field :assignee_may_do_it, :boolean, supplied_by: :host
    end

    command :finish_task, "Say that a task is done",
      by: :order_desk,
      emits: :done,
      rejects: [:done_by_its_assignee, :done_once_when_given],
      from: :given,
      or_rejects: :done_once_when_given do
      actor_is :assignee_id, or_rejects: :done_by_its_assignee
    end

    event :given, "Task given" do
      field :order_id, {:id, :order}
      field :kind, :task_kind
      field :assignee_id, :id
    end

    event :done, "Task done"
  end

  @given %{
    task_id: "task-1",
    order_id: "order-1",
    kind: :confirm_payment,
    assignee_id: "desk-ada"
  }
  @give Map.put(@given, :assignee_may_do_it, true)

  scenario "a task is given to a person who may do it" do
    command :give_task, @give
    expect :given, @given
  end

  scenario "a task is not given to a person who may not do it" do
    command :give_task, %{@give | assignee_may_do_it: false}
    rejected :given_to_who_may_do_it
  end

  scenario "a task is given to another person before it is done" do
    given :given, @given
    command :give_task, %{@give | assignee_id: "desk-bob"}
    expect :given, %{assignee_id: "desk-bob"}
  end

  scenario "a task given again keeps its kind" do
    given :given, @given
    command :give_task, %{@give | kind: :confirm_pick}
    rejected :keeps_its_order_and_kind
  end

  scenario "a task that is done is not given again" do
    given :given, @given
    given :done
    command :give_task, %{@give | assignee_id: "desk-bob"}
    rejected :given_until_done
  end

  scenario "the person it is given to finishes it" do
    actor :order_desk
    as "desk-ada"
    given :given, @given
    command :finish_task
    expect :done
  end

  scenario "a colleague does not finish it" do
    actor :order_desk
    as "desk-bob"
    given :given, @given
    command :finish_task
    rejected :done_by_its_assignee
  end

  scenario "a task is done once" do
    actor :order_desk
    as "desk-ada"
    given :given, @given
    given :done
    command :finish_task
    rejected :done_once_when_given
  end
end
