defmodule ExportRig do
  @moduledoc """
  **An engine fixture, and invented.** A lending desk whose loans EHOS's reader takes,
  written to exercise the export of read models (#808), and nothing more: no workshop
  stands behind it, and no name in it comes from one.
  """

  use Boundary,
    deps: [EhosContract],
    exports: [Domain, Loans, Loan, ShelfList, Borrowers, Branches, LoanCards]
end
