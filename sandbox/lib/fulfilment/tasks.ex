defmodule Fulfilment.Tasks do
  @moduledoc """
  **Invented.** The implementation of `Fulfilment.Contracts.Tasks`: the task's decisions,
  and `Fulfilment.Tasks.Assignees`, which asks EHOS who may do a task.
  """

  # `EhosContract.Auth` does not export `People` from its boundary, so the compiler would
  # warn about the call that the package's own guide gives.
  use Boundary,
    deps: [EhosContract, EhosContract.Auth, Fulfilment.Contracts],
    dirty_xrefs: [EhosContract.Auth.People],
    exports: [Assignees, Task]
end
