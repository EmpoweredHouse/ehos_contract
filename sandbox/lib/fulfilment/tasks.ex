defmodule Fulfilment.Tasks do
  @moduledoc """
  **Invented.** The implementation of `Fulfilment.Contracts.Tasks`: the task's decisions,
  and `Fulfilment.Tasks.Assignees`, which asks EHOS who may do a task.
  """

  use Boundary,
    deps: [EhosContract, EhosContract.Auth, Fulfilment.Contracts],
    exports: [Assignees, Task]
end
