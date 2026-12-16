defmodule ExportRig.Domain do
  @moduledoc """
  **Invented**, like the rest of `ExportRig`. A loan names its shelf and its borrower,
  whose name the desk keeps.
  """

  use EhosContract.Domain, name: :export_rig, language: :en

  context :desk, "Lending desk", subdomain: :core

  actor :clerk, :human, "Clerk"

  subject :borrower, "Borrower"

  subdomain :core, "Core", type: :core
end
