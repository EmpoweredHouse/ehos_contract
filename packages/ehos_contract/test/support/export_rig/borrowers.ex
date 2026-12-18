defmodule ExportRig.Borrowers do
  @moduledoc """
  **Invented.** The borrowers, projected after the dispatch transaction, from the log
  in order: one row per loan, with the borrower's name in the clear. `forget/2` blanks
  the name and keeps the row.
  """

  use ExportRig.Loans, read_model: :borrowers

  import Ecto.Query

  @impl true
  def lent(%Lent{} = lent) do
    repo().insert_all("export_rig_borrowers", [
      %{
        loan_id: lent.loan_id,
        borrower_id: lent.borrower_id,
        name: if(is_binary(lent.name), do: lent.name)
      }
    ])

    :ok
  end

  @impl true
  def forget(:borrower, borrower) do
    repo().update_all(from(r in "export_rig_borrowers", where: r.borrower_id == ^borrower),
      set: [name: nil]
    )

    :ok
  end

  @impl true
  def reset do
    repo().delete_all("export_rig_borrowers")
    :ok
  end

  defp repo, do: Application.fetch_env!(:ehos_contract, :repo)
end
