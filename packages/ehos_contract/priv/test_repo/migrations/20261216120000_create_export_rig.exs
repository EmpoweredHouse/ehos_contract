defmodule EhosContract.TestRepo.Migrations.CreateExportRig do
  @moduledoc """
  The tables of `ExportRig`'s read models (#808): the shelf list, projected in the
  dispatch transaction and keyed by two fields, with a note that does not leave, and the
  borrowers, projected after it, both keeping a borrower's name in the clear; and the
  branches and the loan cards, which EHOS's reader takes as documents.
  """

  use Ecto.Migration

  def change do
    create table(:export_rig_shelf_list, primary_key: false) do
      add :shelf, :bigint, primary_key: true
      add :loan_id, :text, primary_key: true
      add :borrower_id, :text, null: false
      add :name, :text
      add :note, :text
    end

    create index(:export_rig_shelf_list, [:borrower_id])

    create table(:export_rig_borrowers, primary_key: false) do
      add :loan_id, :text, primary_key: true
      add :borrower_id, :text, null: false
      add :name, :text
    end

    create index(:export_rig_borrowers, [:borrower_id])

    create table(:export_rig_branches, primary_key: false) do
      add :branch_id, :text, primary_key: true
      add :name, :text, null: false
    end

    create table(:export_rig_loan_cards, primary_key: false) do
      add :loan_id, :text, primary_key: true
      add :status, :text, null: false
      add :branch_id, :text
      add :borrower_id, :text, null: false
    end
  end
end
