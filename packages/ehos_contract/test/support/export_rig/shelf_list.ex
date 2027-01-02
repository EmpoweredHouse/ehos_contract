defmodule ExportRig.ShelfList do
  @moduledoc """
  **Invented.** The shelf list, projected in the dispatch transaction: one row per
  loan, with the borrower's name in the clear. `forget/2` blanks the name and keeps
  the row.
  """

  use ExportRig.Loans, read_model: :shelf_list

  import Ecto.Query

  @impl true
  def lent(%Lent{} = lent) do
    repo().insert_all("export_rig_shelf_list", [
      %{
        shelf: lent.shelf,
        loan_id: lent.loan_id,
        borrower_id: lent.borrower_id,
        name: if(is_binary(lent.name), do: lent.name)
      }
    ])

    :ok
  end

  @impl true
  def forget(:borrower, borrower) do
    repo().update_all(from(r in "export_rig_shelf_list", where: r.borrower_id == ^borrower),
      set: [name: nil]
    )

    :ok
  end

  @impl true
  def reset do
    repo().delete_all("export_rig_shelf_list")
    :ok
  end

  defp repo, do: Application.fetch_env!(:ehos_contract, :repo)
end
