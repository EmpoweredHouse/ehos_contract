defmodule ExportRig.Branches do
  @moduledoc """
  **Invented.** The branches, projected in the dispatch transaction from the loans
  lent at them: one row per branch, with the name the last loan gave it.
  """

  use ExportRig.Loans, read_model: :branches

  @impl true
  def lent(%Lent{branch_id: nil}), do: :ok

  def lent(%Lent{} = lent) do
    repo().insert_all(
      "export_rig_branches",
      [%{branch_id: lent.branch_id, name: lent.branch_name || lent.branch_id}],
      on_conflict: {:replace, [:name]},
      conflict_target: :branch_id
    )

    :ok
  end

  # A branch row holds nothing of a borrower.
  @impl true
  def forget(:borrower, _borrower), do: :ok

  @impl true
  def reset do
    repo().delete_all("export_rig_branches")
    :ok
  end

  defp repo, do: Application.fetch_env!(:ehos_contract, :repo)
end
