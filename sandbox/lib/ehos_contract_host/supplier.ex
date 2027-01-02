defmodule EhosContractHost.Supplier do
  @moduledoc """
  The host's `EhosContract.Supplier`. A host configures one, and the sandbox holds
  several domains, so each request goes to the stand-in of the domain whose contract
  asks: the library's tariff, and whether a person may do the task that the shop's order
  desk gives them. A domain with none here is not this host's to answer.
  """

  use Boundary, top_level?: true, deps: [EhosContract, Fulfilment, Lending], exports: []

  @behaviour EhosContract.Supplier

  @suppliers %{
    Fulfilment.Domain => Fulfilment.Tasks.Assignees,
    Lending.Domain => Lending.Supplier
  }

  @impl true
  def supply(actor, %{contract: contract} = request) do
    case Map.fetch(@suppliers, EhosContract.Model.fetch(contract).domain) do
      {:ok, supplier} -> supplier.supply(actor, request)
      :error -> {:error, :not_supplied_here}
    end
  end
end
