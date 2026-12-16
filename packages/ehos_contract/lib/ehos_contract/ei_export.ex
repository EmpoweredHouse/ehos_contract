defmodule EhosContract.EiExport do
  @moduledoc """
  The export of an application's read models to EHOS's reader.

  **What leaves** is decided in the contract and the domain, by `ei:` on a read model,
  on its row fields and on a domain value, and written for EHOS by
  `mix ehos_contract.ei_export` (`EhosContract.EiExport.Document`). A read model with a
  `table:` leaves unless it says `ei: :blocked`; the compiler refuses one that would
  send free text nobody decided on (`P8`).

  **EHOS's reader** holds `capability/0`, the capability of no declaration, scoped to
  the views it may read; `EhosContract.Auth` verifies its credential.
  """

  @capability "ehos_export"

  @doc """
  The capability of EHOS's reader, `"ehos_export"`. No declaration has it: it has no dot,
  so no capability a contract derives can equal it, and no role of a domain grants it.
  """
  @spec capability() :: String.t()
  def capability, do: @capability
end
