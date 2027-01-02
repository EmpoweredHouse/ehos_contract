defmodule Fulfilment.Contracts do
  @moduledoc """
  **Invented.** The fulfilment contracts, one per context: orders, the order desk's
  tasks, warehouse and shipping. The run across them is a process module, `Fulfilment.Processes.Order`.
  """

  use Boundary,
    deps: [EhosContract],
    exports: [{Orders, []}, {Shipping, []}, {Tasks, []}, {Warehouse, []}]
end
