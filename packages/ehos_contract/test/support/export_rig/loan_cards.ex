defmodule ExportRig.LoanCards do
  @moduledoc """
  **Invented.** The loan cards, projected in the dispatch transaction: one row per loan,
  with its status, its branch and its borrower.
  """

  use ExportRig.Loans, read_model: :loan_cards

  @impl true
  def lent(%Lent{} = lent) do
    repo().insert_all("export_rig_loan_cards", [
      %{
        loan_id: lent.loan_id,
        status: "lent",
        branch_id: lent.branch_id,
        borrower_id: lent.borrower_id
      }
    ])

    :ok
  end

  # A card holds a borrower's id and nothing of their data.
  @impl true
  def forget(:borrower, _borrower), do: :ok

  @impl true
  def reset do
    repo().delete_all("export_rig_loan_cards")
    :ok
  end

  defp repo, do: Application.fetch_env!(:ehos_contract, :repo)
end
