defmodule ExportRig.Loan do
  @moduledoc "**Invented.** The decider of `ExportRig.Loans`'s loan."

  use ExportRig.Loans, aggregate: :loan

  @impl true
  def lend(%Lend{} = c, _state) do
    emit(%Lent{loan_id: c.loan_id, shelf: c.shelf, borrower_id: c.borrower_id, name: c.name})
  end
end
