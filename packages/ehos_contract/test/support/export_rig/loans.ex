defmodule ExportRig.Loans do
  @moduledoc """
  # THIS CONTRACT IS INVENTED. IT IS NOT CLIENT MATERIAL.

  A loan of a book from a shelf to a borrower. Its two read models are EHOS's reader's:
  the shelf list, projected in the dispatch transaction and keyed by the shelf and the
  loan, and the borrowers, projected after it. Each sends the borrower's name, because
  each says so, and forgets it when the borrower is erased.
  """

  use EhosContract.Contract, domain: ExportRig.Domain, context: :desk, id: "export_rig.loans"

  aggregate :loan, "Loan" do
    identity :loan_id

    command :lend, "Lend a book", by: :clerk, emits: :lent do
      field :shelf, :integer
      field :borrower_id, :id, subject: :borrower
      field :name, :string, personal: :borrower_id
    end

    event :lent, "Book lent" do
      field :shelf, :integer
      field :borrower_id, :id, subject: :borrower
      field :name, :string, personal: :borrower_id
    end
  end

  read_model :shelf_list, "Shelf list",
    projects: :lent,
    table: "export_rig_shelf_list",
    key: [:shelf, :loan_id] do
    field :shelf, :integer, label: "Shelf"
    field :loan_id, :id, label: "Loan"
    field :borrower_id, :id, subject: :borrower, label: "Borrower"
    field :name, :string, personal: :borrower_id, ei: :allowed, label: "Name"
  end

  read_model :borrowers, "Borrowers",
    projects: :lent,
    delivery: :at_least_once,
    table: "export_rig_borrowers",
    key: :loan_id do
    field :loan_id, :id, label: "Loan"
    field :borrower_id, :id, subject: :borrower, label: "Borrower"
    field :name, :string, personal: :borrower_id, ei: :allowed, label: "Name"
  end
end
