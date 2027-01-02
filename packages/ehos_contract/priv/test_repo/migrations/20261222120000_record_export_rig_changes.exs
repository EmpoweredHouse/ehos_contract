defmodule EhosContract.TestRepo.Migrations.RecordExportRigChanges do
  @moduledoc """
  The record of changes of `ExportRig`'s read models, which leave to EHOS's reader: the
  date of each row's last change and the keys of the rows that left.
  """

  use Ecto.Migration

  def change do
    EhosContract.Migrations.record_changes(:export_rig_shelf_list, key: [:shelf, :loan_id])
    EhosContract.Migrations.record_changes(:export_rig_borrowers, key: [:loan_id])
    EhosContract.Migrations.record_changes(:export_rig_branches, key: [:branch_id])
    EhosContract.Migrations.record_changes(:export_rig_loan_cards, key: [:loan_id])
  end
end
