defmodule ExportRig.Domain do
  @moduledoc """
  **Invented**, like the rest of `ExportRig`. A loan names its shelf and its borrower,
  whose name the desk keeps, and may name the branch it was lent at.
  """

  use EhosContract.Domain, name: :export_rig, language: :en

  context :desk, "Lending desk", subdomain: :core

  actor :clerk, :human, "Clerk"

  subject :borrower, "Borrower"

  entity :branch, "Branch", context: :desk, identity: :branch_id

  subdomain :core, "Core", type: :core
end
