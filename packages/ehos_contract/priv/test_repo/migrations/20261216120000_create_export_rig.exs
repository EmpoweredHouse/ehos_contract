defmodule EhosContract.TestRepo.Migrations.CreateExportRig do
  @moduledoc """
  The tables of `ExportRig`'s read models (#808): the shelf list, projected in the
  dispatch transaction and keyed by two fields, and the borrowers, projected after it.
  Both keep a borrower's name in the clear, and both are EHOS's reader's.
  """

  use Ecto.Migration

  def change do
    create table(:export_rig_shelf_list, primary_key: false) do
      add :shelf, :bigint, primary_key: true
      add :loan_id, :text, primary_key: true
      add :borrower_id, :text, null: false
      add :name, :text
    end

    create index(:export_rig_shelf_list, [:borrower_id])

    create table(:export_rig_borrowers, primary_key: false) do
      add :loan_id, :text, primary_key: true
      add :borrower_id, :text, null: false
      add :name, :text
    end

    create index(:export_rig_borrowers, [:borrower_id])
  end
end
