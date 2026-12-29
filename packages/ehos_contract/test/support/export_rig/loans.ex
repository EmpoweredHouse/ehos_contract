defmodule ExportRig.Loans do
  @moduledoc """
  # THIS CONTRACT IS INVENTED. IT IS NOT CLIENT MATERIAL.

  A loan of a book from a shelf to a borrower, at a branch. Its read models are marked for
  EHOS's reader: the shelf list, read as rows, projected in the dispatch transaction and keyed by the shelf
  and the loan, and the borrowers, projected after it, each sending the borrower's name
  because each says so and forgetting it when the borrower is erased; and three read as
  documents: the borrowers, untitled and keyed by an id that refers to nothing, the
  branches, titled by their names, and the loan cards, whose branch is shown by its title
  and whose borrower leaves as a pseudonym.
  """

  use EhosContract.Contract, domain: ExportRig.Domain, context: :desk, id: "export_rig.loans"

  aggregate :loan, "Loan" do
    identity :loan_id

    command :lend, "Lend a book", by: :clerk, emits: :lent do
      field :shelf, :integer
      field :borrower_id, :id, subject: :borrower
      field :name, :string, personal: :borrower_id
      field :branch_id, {:id, :branch}, optional: true
      field :branch_name, :string, optional: true
    end

    event :lent, "Book lent" do
      field :shelf, :integer
      field :borrower_id, :id, subject: :borrower
      field :name, :string, personal: :borrower_id
      field :branch_id, {:id, :branch}, optional: true
      field :branch_name, :string, optional: true
    end
  end

  read_model :shelf_list, "Shelf list",
    projects: :lent,
    table: "export_rig_shelf_list",
    key: [:shelf, :loan_id],
    ei: :rows do
    field :shelf, :integer, label: "Shelf"
    field :loan_id, :id, label: "Loan"
    field :borrower_id, :id, subject: :borrower, label: "Borrower"
    field :name, :string, personal: :borrower_id, ei: :allowed, label: "Name"
    field :note, :string, optional: true, ei: :blocked, label: "Note"
  end

  read_model :borrowers, "Borrowers",
    projects: :lent,
    delivery: :at_least_once,
    table: "export_rig_borrowers",
    key: :loan_id,
    ei: :document do
    field :loan_id, :id, label: "Loan"
    field :borrower_id, :id, subject: :borrower, label: "Borrower"
    field :name, :string, personal: :borrower_id, ei: :allowed, label: "Name"
  end

  read_model :branches, "Branches",
    projects: :lent,
    table: "export_rig_branches",
    key: :branch_id,
    ei: :document,
    title: :name do
    field :branch_id, {:id, :branch}, label: "Branch"
    field :name, :string, ei: :allowed, label: "Name"
  end

  read_model :loan_cards, "Loan cards",
    projects: :lent,
    table: "export_rig_loan_cards",
    key: :loan_id,
    ei: :document,
    title: :loan_id do
    field :loan_id, {:id, :loan}, label: "Loan"
    field :status, {:enum, [lent: "On loan", returned: "Returned"]}, label: "Status"
    field :branch_id, {:id, :branch}, optional: true, label: "Branch"
    field :borrower_id, :id, subject: :borrower, label: "Borrower"
  end
end
